require 'test_helper'

# One test per line of the "Workflow Rules" spec. IDs match docs/spec_checklist.md.
class WorkflowRulesSpecTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  def wr(**a)
    WorkflowRule.publish_new!({ category: 'routing', applies_to: 'Judge', corpus_scope: 'all', rule_text: 'Route X to Y.',
                                effective_date: Date.current, status: 'active' }.merge(a))
  end

  def insert_attrs(row, **o)
    row.attributes.except('id').merge(o)
  end

  test 'WR-1.1 Workflow Rules is in the Governance menu alongside Rules' do
    sign_in spec_admin
    get admin_workflow_rules_path
    assert_response :success
    assert_equal ['Rules', 'Workflow Rules', 'Corpus Sources'], menu_items('Governance')
    assert_select "li.menu-item.active a[href='#{admin_workflow_rules_path}']"
    assert_empty menu_items('Data Tables') & ['Workflow Rules']
  end

  test 'WR-1.2 defines how the bots work together: routing, communication limits and Judge behavior are all expressible and readable by bots' do
    %w[routing communication_limit judge_behavior].each { |c| assert wr(category: c, rule_text: "A #{c} rule.").persisted? }
    judge = bot_connection('Judge', %w[governance])
    got = mcp_data(judge, 'list_workflow_rules', { applies_to: 'Judge' })['workflow_rules']
    assert_equal %w[routing communication_limit judge_behavior], got.map { |r| r['category'] }
    assert_includes tool_names(judge), 'get_workflow_rule'
  end

  test 'WR-2.1 rule_id is a stable WR-001 id that never changes across versions' do
    a = wr
    assert_equal ['WR-001', 'WR-002'], [a.rule_id, wr.rule_id]
    assert_equal 'WR-001', a.publish_version!(rule_text: 'v2', effective_date: Date.current, status: 'active').rule_id
    assert_equal 'WR-020', wr(rule_id: 'wr-020').rule_id
    %w[WR-1 R-001 WR001].each { |bad| refute WorkflowRule.new(insert_attrs(a, 'rule_id' => bad, 'version' => 9)).valid?, bad }
    db_rejects { a.update_columns(rule_id: 'WR-099') }
    assert_raises(ActiveRecord::StatementInvalid) { WorkflowRule.new(insert_attrs(a, 'rule_id' => 'BAD-1', 'version' => 9, 'status' => 'draft', 'active' => false)).save!(validate: false) }
  end

  test 'WR-2.2 rule_text is the full rule text' do
    text = "Line one.\nβίβλος — בְּרֵאשִׁית\n" * 3000
    assert_equal :text, WorkflowRule.columns_hash['rule_text'].type
    assert_equal text, wr(rule_text: text).reload.rule_text
    refute WorkflowRule.new(category: 'routing', applies_to: 'x', corpus_scope: 'all', rule_text: '', effective_date: Date.current, status: 'draft').valid?
  end

  test 'WR-2.3 category is routing, communication_limit, judge_behavior, escalation or manager_behavior' do
    assert_equal %w[routing communication_limit judge_behavior escalation manager_behavior], WorkflowRule::CATEGORIES
    WorkflowRule::CATEGORIES.each { |c| assert wr(category: c).persisted?, c }
    %w[other Routing logistics].each { |c| refute WorkflowRule.new(category: c, applies_to: 'x', corpus_scope: 'all', rule_text: 'x', effective_date: Date.current, status: 'draft').valid?, c }
    assert_match(/routing.*communication_limit.*judge_behavior.*escalation.*manager_behavior/m, check_constraints(WorkflowRule))
  end

  test 'WR-2.4 manager_behavior covers the Manager bot rules: run IDs, routing verses, tracking status, token counts, escalations' do
    sign_in spec_admin
    get new_admin_workflow_rule_path
    body = response.body
    %w[run\ IDs routes\ verses tracks\ status token\ counts escalations].each { |phrase| assert_match(/#{phrase}/, body, phrase) }
    wr(category: 'manager_behavior', applies_to: 'Manager', rule_text: 'Assign a run ID, route verses, track status, log token counts, package escalations for Jeff.')
    manager = bot_connection('Manager', %w[governance])
    got = mcp_data(manager, 'list_workflow_rules', { applies_to: 'Manager', category: 'manager_behavior' })['workflow_rules']
    assert_equal ['manager_behavior'], got.map { |r| r['category'] }
  end

  test 'WR-2.5 applies_to is a bot name or "all"' do
    assert_equal 'Judge', wr(applies_to: ' Judge ').applies_to
    assert_equal 'all', wr(applies_to: 'ALL').applies_to
    assert_equal 'Manager', wr(applies_to: 'Manager').applies_to
    refute WorkflowRule.new(category: 'routing', applies_to: '  ', corpus_scope: 'all', rule_text: 'x', effective_date: Date.current, status: 'draft').valid?
    db_rejects { WorkflowRule.connection.execute("UPDATE workflow_rules SET applies_to = ''") } if WorkflowRule.exists?
  end

  test 'WR-2.6 corpus_scope is one corpus or "all"; corpora are never mixed' do
    assert_equal ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran', 'all'], WorkflowRule::CORPUS_SCOPES
    WorkflowRule::CORPUS_SCOPES.each { |c| assert wr(corpus_scope: c).persisted?, c }
    ['Bible', 'All', 'Greek OT (LXX)'].each { |c| refute WorkflowRule.new(category: 'routing', applies_to: 'x', corpus_scope: c, rule_text: 'x', effective_date: Date.current, status: 'draft').valid?, c }
    r = wr(corpus_scope: 'Quran')
    refute WorkflowRule.new(rule_id: r.rule_id, category: 'routing', applies_to: 'x', corpus_scope: 'Hebrew OT', rule_text: 'x', effective_date: Date.current, status: 'draft', version: 2).valid?
    db_rejects { r.update_columns(corpus_scope: 'Hebrew OT') }
    judge = bot_connection('Judge', %w[governance])
    heb = wr(corpus_scope: 'Hebrew OT', rule_text: 'Hebrew only.')
    ids = mcp_data(judge, 'list_workflow_rules', { applies_to: 'Judge', corpus: 'Hebrew OT' })['workflow_rules'].map { |x| x['rule_id'] }
    assert_includes ids, heb.rule_id
    refute_includes ids, r.rule_id
  end

  test 'WR-2.7 version is an integer' do
    assert_equal :integer, WorkflowRule.columns_hash['version'].type
    r = wr
    v2 = r.publish_version!(rule_text: 'two', effective_date: Date.current, status: 'active')
    assert_equal [1, 2], [r.version, v2.version]
    refute WorkflowRule.new(insert_attrs(r, 'rule_id' => 'WR-070', 'version' => 0, 'status' => 'draft', 'active' => false)).valid?
  end

  test 'WR-2.8 active is a boolean' do
    assert_equal :boolean, WorkflowRule.columns_hash['active'].type
    r = wr
    v2 = r.publish_version!(rule_text: 'two', effective_date: Date.current, status: 'active')
    assert_equal [false, true], [r.reload.active, v2.active]
  end

  test 'WR-2.9 effective_date is the date the rule takes effect' do
    assert_equal :date, WorkflowRule.columns_hash['effective_date'].type
    refute WorkflowRule.columns_hash['effective_date'].null
    assert_equal Date.new(2027, 1, 5), wr(effective_date: Date.new(2027, 1, 5)).effective_date
    refute WorkflowRule.new(category: 'routing', applies_to: 'x', corpus_scope: 'all', rule_text: 'x', effective_date: nil, status: 'draft').valid?
  end

  test 'WR-2.10 status is active, retired or draft' do
    assert_equal %w[active retired draft], WorkflowRule::STATUSES
    wr(status: 'draft')
    r = wr
    r.retire!
    assert_equal 'retired', r.reload.status
    refute WorkflowRule.new(category: 'routing', applies_to: 'x', corpus_scope: 'all', rule_text: 'x', effective_date: Date.current, status: 'weird').valid?
    assert_match(/active.*retired.*draft/m, check_constraints(WorkflowRule))
  end

  test 'WR-3.1 unique constraint on rule_id plus version' do
    assert_includes index_columns(WorkflowRule, unique: true), %w[rule_id version]
    r = wr
    assert_raises(ActiveRecord::RecordNotUnique) { WorkflowRule.new(insert_attrs(r, 'status' => 'draft', 'active' => false)).save!(validate: false) }
  end

  test 'WR-3.2 old rows are never deleted' do
    r = wr
    refute r.destroy
    assert_raises(ActiveRecord::RecordNotDestroyed) { r.destroy! }
    db_rejects { WorkflowRule.where(id: r.id).delete_all }
    db_rejects { WorkflowRule.connection.execute('TRUNCATE workflow_rules') }
    db_rejects { WorkflowRule.where(id: r.id).update_all(rule_text: 'history rewritten') }
    sign_in spec_admin
    assert_raises(ActionController::RoutingError) { delete admin_workflow_rule_path(r) }
    assert_equal 'Route X to Y.', r.reload.rule_text
  end

  test 'WR-3.3 an update inserts the next version with active true and deactivates the previous row' do
    sign_in spec_admin
    post admin_workflow_rules_path, params: { workflow_rule: { category: 'routing', applies_to: 'Judge', corpus_scope: 'all', rule_id: '', rule_text: 'one', effective_date: Date.current, status: 'active' } }
    v1 = WorkflowRule.sole
    put admin_workflow_rule_path(v1), params: { workflow_rule: { rule_text: 'two', applies_to: 'Judge', effective_date: Date.current, status: 'active' } }
    assert_equal [[1, false, 'one'], [2, true, 'two']], WorkflowRule.where(rule_id: 'WR-001').order(:version).map { |r| [r.version, r.active, r.rule_text] }
    assert_equal 1, WorkflowRule.where(rule_id: 'WR-001', active: true).count
  end

  test 'WR-3.4 bots query WHERE active = true AND (applies_to = ? OR applies_to = all)' do
    assert_match(/"active" = TRUE AND \(applies_to = 'Judge' OR applies_to = 'all'\)/, WorkflowRule.active_for_bot('Judge').to_sql)
    wr(applies_to: 'Judge', rule_text: 'judge')
    wr(applies_to: 'all', rule_text: 'everyone')
    wr(applies_to: 'Manager', rule_text: 'manager')
    wr(applies_to: 'Judge', status: 'draft')
    wr(applies_to: 'Judge').retire!
    bot = bot_connection('Judge', %w[governance])
    texts = ->(who) { mcp_data(bot, 'list_workflow_rules', { applies_to: who })['workflow_rules'].map { |r| r['rule_text'] }.sort }
    assert_equal %w[everyone judge], texts.call('Judge')
    assert_equal %w[everyone manager], texts.call('Manager')
    assert_equal %w[everyone], texts.call('Nobody')
  end

  test 'WR-3.5 index on active, category, corpus_scope' do
    assert_includes index_columns(WorkflowRule), %w[active category corpus_scope]
  end

  test 'WR-4.1 bots may read through MCP but never write' do
    r = wr
    bot = bot_connection('Judge', %w[governance])
    assert_includes tool_names(bot), 'list_workflow_rules'
    [LsvMcp::Tools::GetWorkflowRule, LsvMcp::Tools::ListWorkflowRules].each do |t|
      refute t.writes?
      assert_db_rejects { t.send(:read_only) { WorkflowRule.where(id: r.id).update_all(status: 'retired', active: false) } }
    end
    assert_equal 'active', r.reload.status
  end

  test 'WR-4.2 there is no MCP override path' do
    r = wr
    all = bot_connection('Manager', GrokBotConnection::SCOPES.keys)
    assert_equal %w[get_workflow_rule list_workflow_rules], tool_names(all).grep(/workflow_rule/).sort
    %w[create_workflow_rule update_workflow_rule delete_workflow_rule retire_workflow_rule override_workflow_rule].each { |n| assert mcp(all, n, { rule_id: r.rule_id }).first, n }
    LsvMcp::Server::TOOLS.select(&:writes?).each { |t| refute_match(/workflow/i, t.input_schema.to_h.to_json + t.description) }
    assert_equal 'Route X to Y.', r.reload.rule_text
  end

  test 'WR-4.3 writes only through the admin dashboard, by an authorized admin' do
    r = wr
    params = { workflow_rule: { category: 'routing', applies_to: 'all', corpus_scope: 'all', rule_text: 'x', effective_date: Date.current, status: 'active' } }
    sign_in spec_member
    post admin_workflow_rules_path, params: params
    put admin_workflow_rule_path(r), params: { workflow_rule: { rule_text: 'hacked', effective_date: Date.current, status: 'active' } }
    put retire_admin_workflow_rule_path(r)
    sign_out spec_member
    post admin_workflow_rules_path, params: params
    assert_equal [1, true], [WorkflowRule.count, r.reload.active]
    sign_in spec_admin
    post admin_workflow_rules_path, params: params
    assert_equal 2, WorkflowRule.count
  end

  test 'WR-5.1 every read goes through MCP' do
    r = wr
    routes_for('workflow_rule').each { |_verb, path| assert path.start_with?('/admin'), path }
    reader = bot_connection(nil, %w[governance])
    assert_equal r.rule_id, mcp_data(reader, 'get_workflow_rule', { rule_id: r.rule_id })['workflow_rule']['rule_id']
  end

  test 'WR-5.2 nothing may be cached (server side): no-store and no validators' do
    r = wr
    reader = bot_connection(nil, %w[governance])
    mcp_data(reader, 'get_workflow_rule', { rule_id: r.rule_id })
    no_cache_headers!
    mcp_data(reader, 'list_workflow_rules', { applies_to: 'Judge' })
    no_cache_headers!
    assert_match(/do not reuse an earlier answer/, LsvMcp::Tools::ListWorkflowRules.description)
  end

  test 'WR-5.3 the single source of truth is the LSV database: answers are live' do
    r = wr
    reader = bot_connection(nil, %w[governance])
    assert_equal 'Route X to Y.', mcp_data(reader, 'get_workflow_rule', { rule_id: r.rule_id })['workflow_rule']['rule_text']
    sign_in spec_admin
    put admin_workflow_rule_path(r), params: { workflow_rule: { rule_text: 'Changed.', applies_to: 'Judge', effective_date: Date.current, status: 'active' } }
    sign_out spec_admin
    assert_equal 'Changed.', mcp_data(reader, 'get_workflow_rule', { rule_id: r.rule_id })['workflow_rule']['rule_text']
  end
end
