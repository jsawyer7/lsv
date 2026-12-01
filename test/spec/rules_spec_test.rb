require 'test_helper'

# One test per line of the "Governance / Rules" spec (including its Section 7, Corpus Sources). IDs match docs/spec_checklist.md.
class RulesSpecTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  def rule(**a)
    Rule.publish_new!({ corpus_scope: 'Hebrew OT', rule_text: 'Translate literally.', effective_date: Date.current, status: 'active' }.merge(a))
  end

  def insert_attrs(row, **o)
    row.attributes.except('id').merge(o)
  end

  test 'RU-1.1 Governance is a new admin menu section, separate from Data Tables' do
    sign_in spec_admin
    get admin_rules_path
    assert_response :success
    labels = css_select('a.menu-toggle div').map(&:text)
    assert_includes labels, 'Governance'
    assert_includes labels, 'Data Tables'
    assert_equal 1, labels.count('Governance')
    refute_equal menu_group('Governance'), menu_group('Data Tables')
    assert_empty menu_items('Governance') & menu_items('Data Tables')
  end

  test 'RU-1.2 Governance holds the tables that control how translation work gets done, not source data' do
    sign_in spec_admin
    get admin_rules_path
    assert_equal ['Rules', 'Workflow Rules', 'Corpus Sources'], menu_items('Governance')
    source_data = ['Books', 'Canons', 'Canon Books', 'Sources', 'Languages', 'Text Contents', 'Dictionary', 'Text Translations']
    assert_empty menu_items('Governance') & source_data
    assert_empty menu_items('Data Tables') & ['Rules', 'Workflow Rules', 'Corpus Sources']
  end

  test 'RU-2.1 a table called Rules exists within Governance' do
    assert Rule.table_exists?
    assert_equal 'rules', Rule.table_name
    sign_in spec_admin
    get admin_rules_path
    assert_response :success
    assert_equal 'Rules', menu_items('Governance').first
    assert_select "li.menu-item.active a[href='#{admin_rules_path}']"
  end

  test 'RU-3.1 rule_id is stable, unique and looks like R-HEB-014' do
    manual = rule(rule_id: 'R-HEB-014')
    assert_equal 'R-HEB-014', manual.rule_id
    assert_match(/\AR-HEB-\d{3}\z/, rule.rule_id)
    assert_equal 'R-HEB-015', Rule.where(corpus_scope: 'Hebrew OT').order(:rule_id).last.rule_id
    v2 = manual.publish_version!(rule_text: 'v2', effective_date: Date.current, status: 'active')
    assert_equal 'R-HEB-014', v2.rule_id
    refute Rule.new(rule_id: 'R-HEB-1', corpus_scope: 'Hebrew OT', rule_text: 'x', effective_date: Date.current, status: 'draft', version: 1).valid?
    db_rejects { manual.update_columns(rule_id: 'R-HEB-099') }
    assert_equal %w[R-LXX-001 R-GNT-001 R-QUR-001], ['Greek OT/LXX', 'Greek NT', 'Quran'].map { |c| rule(corpus_scope: c).rule_id }
  end

  test 'RU-3.2 rule_text holds the full rule text' do
    text = "Rule line one.\nבְּרֵאשִׁית — βίβλος\n" * 3000
    assert_equal :text, Rule.columns_hash['rule_text'].type
    assert_equal text, rule(rule_text: text).reload.rule_text
    refute Rule.new(corpus_scope: 'Quran', rule_text: '', effective_date: Date.current, status: 'draft').valid?
  end

  test 'RU-3.3 corpus_scope is one corpus per rule and rules are never mixed across corpora (label deviation: Greek OT/LXX)' do
    assert_equal ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran'], Rule::CORPORA
    refute Rule.new(corpus_scope: 'Greek OT (LXX)', rule_text: 'x', effective_date: Date.current, status: 'draft').valid?, 'the spelling in the other specs is Greek OT/LXX'
    refute Rule.new(rule_id: 'R-HEB-020', corpus_scope: 'Quran', rule_text: 'x', effective_date: Date.current, status: 'draft', version: 1).valid?
    db_rejects { Rule.new(rule_id: 'R-HEB-021', corpus_scope: 'Quran', rule_text: 'x', effective_date: Date.current, status: 'draft', version: 1, active: false).save!(validate: false) }
    heb = rule
    quran = rule(corpus_scope: 'Quran')
    bad = Rule.new(rule_id: heb.rule_id, corpus_scope: 'Quran', rule_text: 'x', effective_date: Date.current, status: 'draft', version: 2)
    refute bad.valid?
    reader = bot_connection(nil, %w[governance])
    listed = mcp_data(reader, 'list_rules', { corpus: 'Quran' })['rules']
    assert_equal [quran.rule_id], listed.map { |r| r['rule_id'] }
    assert_equal ['Quran'], listed.map { |r| r['corpus_scope'] }.uniq
  end

  test 'RU-3.4 version is an integer that increments each time the rule text changes' do
    assert_equal :integer, Rule.columns_hash['version'].type
    r = rule
    v2 = r.publish_version!(rule_text: 'two', effective_date: Date.current, status: 'active')
    v3 = v2.publish_version!(rule_text: 'three', effective_date: Date.current, status: 'active')
    assert_equal [1, 2, 3], [r.version, v2.version, v3.version]
    assert_equal %w[Translate\ literally. two three], Rule.where(rule_id: r.rule_id).order(:version).pluck(:rule_text)
  end

  test 'RU-3.5 active is a boolean' do
    assert_equal :boolean, Rule.columns_hash['active'].type
    r = rule
    v2 = r.publish_version!(rule_text: 'two', effective_date: Date.current, status: 'active')
    assert_equal [false, true], [r.reload.active, v2.active]
  end

  test 'RU-3.6 effective_date is the date the rule became active' do
    assert_equal :date, Rule.columns_hash['effective_date'].type
    refute Rule.columns_hash['effective_date'].null
    assert_equal Date.new(2026, 12, 1), rule(effective_date: Date.new(2026, 12, 1)).effective_date
    refute Rule.new(corpus_scope: 'Quran', rule_text: 'x', effective_date: nil, status: 'draft').valid?
  end

  test 'RU-3.7 status is active, retired or draft' do
    assert_equal %w[active retired draft], Rule::STATUSES
    rule(status: 'draft')
    r = rule
    r.retire!
    assert_equal 'retired', r.reload.status
    refute Rule.new(corpus_scope: 'Quran', rule_text: 'x', effective_date: Date.current, status: 'weird').valid?
    assert_match(/active.*retired.*draft/m, check_constraints(Rule))
  end

  test 'RU-4.1 unique rule_id plus version, full history preserved, old versions never deleted' do
    assert_includes index_columns(Rule, unique: true), %w[rule_id version]
    r = rule
    assert_raises(ActiveRecord::RecordNotUnique) { Rule.new(insert_attrs(r, 'status' => 'draft', 'active' => false)).save!(validate: false) }
    v2 = r.publish_version!(rule_text: 'two', effective_date: Date.current, status: 'active')
    assert_equal [r.id, v2.id], Rule.where(rule_id: r.rule_id).order(:version).pluck(:id)
    refute r.destroy
    assert_raises(ActiveRecord::RecordNotDestroyed) { r.destroy! }
    db_rejects { Rule.where(id: r.id).delete_all }
    db_rejects { Rule.connection.execute('TRUNCATE rules') }
    db_rejects { Rule.where(id: r.id).update_all(rule_text: 'history rewritten') }
    sign_in spec_admin
    assert_raises(ActionController::RoutingError) { delete admin_rule_path(r) }
    assert_equal 'Translate literally.', r.reload.rule_text
  end

  test 'RU-4.2 an update inserts the next version with active true and sets the previous version inactive' do
    sign_in spec_admin
    post admin_rules_path, params: { rule: { corpus_scope: 'Hebrew OT', rule_id: '', rule_text: 'one', effective_date: Date.current, status: 'active' } }
    v1 = Rule.sole
    put admin_rule_path(v1), params: { rule: { rule_text: 'two', effective_date: Date.current, status: 'active' } }
    assert_equal [[1, false, 'one'], [2, true, 'two']], Rule.where(rule_id: 'R-HEB-001').order(:version).map { |r| [r.version, r.active, r.rule_text] }
    assert_equal 1, Rule.where(rule_id: 'R-HEB-001', active: true).count
  end

  test 'RU-4.3 bots always query SELECT * FROM rules WHERE rule_id = ? AND active = true' do
    assert_match(/SELECT "rules".\* FROM "rules" WHERE "rules"."rule_id" = 'R-HEB-001' AND "rules"."active" = TRUE/, Rule.where(rule_id: 'R-HEB-001', active: true).to_sql)
    r = rule
    reader = bot_connection(nil, %w[governance])
    v2 = r.publish_version!(rule_text: 'live', effective_date: Date.current, status: 'active')
    assert_equal ['live', v2.version], mcp_data(reader, 'get_rule', { rule_id: r.rule_id })['rule'].values_at('rule_text', 'version')
    v2.publish_version!(rule_text: 'draft only', effective_date: Date.current, status: 'draft')
    assert_equal 'live', mcp_data(reader, 'get_rule', { rule_id: r.rule_id })['rule']['rule_text']
    Rule.active_for(r.rule_id).retire!
    assert mcp(reader, 'get_rule', { rule_id: r.rule_id }).first
  end

  test 'RU-4.4 index on active plus corpus_scope' do
    assert_includes index_columns(Rule), %w[active corpus_scope]
  end

  test 'RU-5.1 every read goes through MCP; nothing is cached; rules live in LSV (server side)' do
    r = rule
    routes_for('/rules').reject { |_, p| p.include?('workflow') }.each { |_verb, path| assert path.start_with?('/admin'), path }
    reader = bot_connection(nil, %w[governance])
    mcp_data(reader, 'get_rule', { rule_id: r.rule_id })
    no_cache_headers!
    mcp_data(reader, 'list_rules', { corpus: 'Hebrew OT' })
    no_cache_headers!
    sign_in spec_admin
    put admin_rule_path(r), params: { rule: { rule_text: 'changed', effective_date: Date.current, status: 'active' } }
    sign_out spec_admin
    assert_equal 'changed', mcp_data(reader, 'get_rule', { rule_id: r.rule_id })['rule']['rule_text']
    assert_match(/do not reuse an earlier answer/, LsvMcp::Tools::GetRule.description)
  end

  test 'RU-5.2 writes happen only through the admin dashboard' do
    params = { rule: { corpus_scope: 'Quran', rule_text: 'x', effective_date: Date.current, status: 'active' } }
    sign_in spec_member
    post admin_rules_path, params: params
    sign_out spec_member
    post admin_rules_path, params: params
    assert_equal 0, Rule.count
    sign_in spec_admin
    post admin_rules_path, params: params
    assert_equal 1, Rule.count
  end

  test 'RU-6.1 bots may read Rules through MCP but never write' do
    r = rule
    bot = bot_connection('Judge', %w[governance])
    assert_includes tool_names(bot), 'get_rule'
    assert_includes tool_names(bot), 'list_rules'
    [LsvMcp::Tools::GetRule, LsvMcp::Tools::ListRules].each do |t|
      refute t.writes?
      assert_equal true, t.annotations_value.read_only_hint
      assert_db_rejects { t.send(:read_only) { Rule.where(id: r.id).update_all(status: 'retired', active: false) } }
    end
    assert_equal 'active', r.reload.status
  end

  test 'RU-6.2 there is no MCP override path' do
    r = rule
    all = bot_connection('Manager', GrokBotConnection::SCOPES.keys)
    assert_equal %w[get_rule list_rules], tool_names(all).grep(/\A(get|list|create|update|delete|set|override|retire)_rule/).sort
    %w[create_rule update_rule delete_rule retire_rule set_rule override_rule].each { |n| assert mcp(all, n, { rule_id: r.rule_id, rule_text: 'hacked' }).first, n }
    LsvMcp::Server::TOOLS.select(&:writes?).each { |t| refute_match(/\brules?\b/i, t.input_schema.to_h.keys.to_json + t.tool_name) }
    assert_equal 'Translate literally.', r.reload.rule_text
  end

  test 'RU-6.3 all writes happen through the admin dashboard by an authorized admin only' do
    r = rule
    sign_in spec_member
    put admin_rule_path(r), params: { rule: { rule_text: 'hacked', effective_date: Date.current, status: 'active' } }
    put retire_admin_rule_path(r)
    sign_out spec_member
    put admin_rule_path(r), params: { rule: { rule_text: 'hacked', effective_date: Date.current, status: 'active' } }
    assert_equal [1, true], [Rule.count, r.reload.active]
    sign_in spec_admin
    put admin_rule_path(r), params: { rule: { rule_text: 'by admin', effective_date: Date.current, status: 'active' } }
    assert_equal 2, Rule.count
    assert_equal spec_admin, Rule.active_for(r.rule_id).updated_by
  end

  test 'RU-7.1 Section 7 (Corpus Sources) is delivered next to Rules in Governance, see the CS tests' do
    sign_in spec_admin
    get admin_corpus_sources_path
    assert_equal ['Rules', 'Workflow Rules', 'Corpus Sources'], menu_items('Governance')
    assert CorpusSource.table_exists?
    assert_equal 20, File.read(Rails.root.join('docs/spec_checklist.md')).scan(/^\| CS-\d\.\d+ /).size
  end
end
