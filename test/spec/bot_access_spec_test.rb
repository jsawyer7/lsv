require 'test_helper'

# One test per ruling in section 7 of docs/spec_checklist.md ("Bot access", Jeff Sawyer, Dec 2026). IDs match the doc.
class BotAccessSpecTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  READS = %w[scripture governance book_briefs decision_trail translation_runs].freeze
  WRITE_TOOLS = %w[record_decision update_translation_run write_final_verse].freeze

  setup do
    ActiveRecord::Base.connection.reset_pk_sequence!('translation_runs')
    ActiveRecord::Base.connection.reset_pk_sequence!('decision_trails')
    @verse = make_verse
    @run = make_run(text_content: @verse, status: 'in_progress', assigned_bots: ['Lexicon'])
    @rule = Rule.publish_new!(corpus_scope: 'Hebrew OT', rule_text: 'Be literal.', effective_date: Date.current, status: 'active')
    @wr = WorkflowRule.publish_new!(category: 'routing', applies_to: 'all', corpus_scope: 'all', rule_text: 'Route.', effective_date: Date.current, status: 'active')
    @brief = BookBrief.publish_new!(book: run_world[:book], corpus: 'Hebrew OT', brief_text: 'Origins.', effective_date: Date.current, status: 'active')
  end

  def group(code, role, scopes)
    BotGroup.create!(code: code, name: "#{code} bots", role: role, scopes: scopes)
  end

  def member(group, label)
    GrokBotConnection.create!(name: "#{group.code} - #{label}", bot_group: group)
  end

  def run_args(**a)
    { translation_run_id: @run.translation_run_id, round_number: 1, output_type: 'draft', output_text: 'Draft.' }.merge(a)
  end

  test 'BA-1.1 Governance (Rules, Workflow Rules, Corpus Sources) is read-only for bots' do
    governance = %w[get_corpus_sources get_rule get_workflow_rule list_rules list_workflow_rules]
    assert_equal governance, LsvMcp::Server::TOOLS.select { |t| t.scope == 'governance' }.map(&:tool_name).sort
    LsvMcp::Server::TOOLS.select { |t| t.scope == 'governance' }.each { |t| refute t.writes?, t.tool_name }
    # even a connection holding EVERY scope has no tool that creates or changes a rule, a workflow rule or a corpus source
    everything = bot_connection('Manager', GrokBotConnection::SCOPES.keys)
    names = tool_names(everything)
    assert_empty names.grep(/(create|update|edit|delete|publish|retire|set).*(rule|corpus)/)
    before = [Rule.count, WorkflowRule.count, CorpusSource.count]
    %w[create_rule update_rule publish_rule retire_rule create_workflow_rule update_workflow_rule update_corpus_source create_corpus_source].each do |name|
      assert mcp(everything, name, { rule_text: 'x', corpus: 'Hebrew OT' }).first, name
    end
    assert_equal before, [Rule.count, WorkflowRule.count, CorpusSource.count]
    # and the read tools work
    reader = bot_connection(nil, %w[governance])
    assert_equal ['R-HEB-001'], mcp_data(reader, 'list_rules', { corpus: 'Hebrew OT' })['rules'].map { |r| r['rule_id'] }
    assert_equal ['WR-001'], mcp_data(reader, 'list_workflow_rules', { applies_to: 'Judge' })['workflow_rules'].map { |r| r['rule_id'] }
    assert mcp_data(reader, 'get_corpus_sources', { corpus: 'Hebrew OT' })
  end

  test 'BA-1.2 Translation Runs are read-only for bots' do
    assert_equal %w[get_translation_run list_translation_runs], LsvMcp::Server::TOOLS.select { |t| t.scope == 'translation_runs' }.map(&:tool_name).sort
    # every non-Manager role, with every scope a non-Manager may hold, still has no tool that changes a run
    non_manager_scopes = GrokBotConnection::SCOPES.keys - GrokBotConnection::MANAGER_ONLY_SCOPES
    (TranslationRun::BOT_NAMES - ['Manager']).each do |role|
      bot = bot_connection(role, non_manager_scopes)
      assert_empty tool_names(bot) & %w[update_translation_run write_final_verse], role
      assert mcp(bot, 'update_translation_run', { translation_run_id: 'TR-001', status: 'approved' }).first, role
    end
    # a group that tried to give such a role the write scope would be invalid
    refute BotGroup.new(code: 'JD', name: 'Judges', role: 'Judge', scopes: %w[translation_runs_write]).valid?
    refute GrokBotConnection.new(name: 'J', bot_name: 'Judge', scopes: %w[translation_runs_write]).valid?
    assert_equal ['in_progress', 1, {}], @run.reload.values_at(:status, :current_round, :token_counts)
    reader = bot_connection(nil, %w[translation_runs])
    assert_equal 'in_progress', mcp_data(reader, 'get_translation_run', { translation_run_id: 'TR-001' })['translation_run']['status']
  end

  test 'BA-1.3 the Decision Trail is write (append) for bots, with no edit and no delete' do
    writer = bot_connection('Translator', %w[decision_trail decision_trail_write])
    assert_equal %w[get_decision list_decisions record_decision], tool_names(writer).sort
    assert_equal ['record_decision'], LsvMcp::Server::TOOLS.select { |t| t.scope == 'decision_trail_write' }.map(&:tool_name)
    saved = mcp_data(writer, 'record_decision', run_args)['decision']
    %w[update_decision edit_decision delete_decision remove_decision override_decision].each do |name|
      assert mcp(writer, name, { decision_id: saved['decision_id'], output_text: 'tampered' }).first, name
    end
    row = DecisionTrail.find_by!(decision_id: saved['decision_id'])
    assert_raises(ActiveRecord::ReadOnlyRecord) { row.update(output_text: 'changed') }
    assert_db_rejects { DecisionTrail.where(id: row.id).update_all(output_text: 'x') }
    assert_db_rejects { DecisionTrail.where(id: row.id).delete_all }
    assert_equal ['Draft.', 1], [row.reload.output_text, DecisionTrail.count]
  end

  test 'BA-1.4 bots read everything as they work together, whichever run it is and whoever wrote it' do
    team = group('RL', 'Rules Checker', READS + %w[decision_trail_write])
    bot = member(team, 'Rules Team #1')
    other_run = make_run(text_content: make_verse(verse: '2'), status: 'in_progress', assigned_bots: ['Judge'])
    DecisionTrail.create!(translation_run: @run, bot_name: 'Lexicon', round_number: 1, output_type: 'word_file', output_text: 'Lexicon words.')
    DecisionTrail.create!(translation_run: other_run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'A ruling elsewhere.')
    [@run, other_run].each do |r|
      assert_equal 1, mcp_data(bot, 'list_decisions', { translation_run_id: r.translation_run_id })['decisions'].size, r.translation_run_id
    end
    assert_equal 2, mcp_data(bot, 'list_translation_runs')['total']
    assert_equal ['R-HEB-001'], mcp_data(bot, 'list_rules', { corpus: 'Hebrew OT' })['rules'].map { |r| r['rule_id'] }
    assert_equal ['WR-001'], mcp_data(bot, 'list_workflow_rules', { applies_to: 'Rules Checker' })['workflow_rules'].map { |r| r['rule_id'] }
    assert mcp_data(bot, 'get_corpus_sources', { corpus: 'Hebrew OT' })
    assert_equal 'Origins.', mcp_data(bot, 'get_book_brief', { book: 'GEN', corpus: 'Hebrew OT' })['book_brief']['brief_text']
    assert mcp_data(bot, 'get_verses', { source: 'MT_WLC', book: 'GEN', chapter: 1, verse_from: 1 })
  end

  test 'BA-2.1 a single field is available to MCP: the Manager updates the run status once the run is complete' do
    manager_group = group('MG', 'Manager', READS + %w[translation_runs_write verse_write])
    manager = member(manager_group, 'Manager')
    props = LsvMcp::Tools::UpdateTranslationRun.input_schema.to_h[:properties]
    assert_equal %w[status translation_run_id], props.keys.map(&:to_s).sort
    assert_equal %w[approved rejected], props[:status][:enum].sort
    @run.update!(status: 'judge_review')
    # not complete until the Judge has ruled
    error, text = mcp(manager, 'update_translation_run', { translation_run_id: 'TR-001', status: 'approved' })
    assert error
    assert_match(/Judge has not recorded a ruling/, text)
    DecisionTrail.create!(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'Approved.')
    before = @run.reload.attributes.except('status', 'completed_at', 'updated_at')
    got = mcp_data(manager, 'update_translation_run', { translation_run_id: 'TR-001', status: 'approved' })
    assert_equal ['approved', false], [got['translation_run']['status'], got['already_recorded']]
    assert_equal before, @run.reload.attributes.except('status', 'completed_at', 'updated_at'), 'only the status (and its timestamp) changed'
    assert_equal true, mcp_data(manager, 'update_translation_run', { translation_run_id: 'TR-001', status: 'approved' })['already_recorded']
    # and no other field can be sent
    %i[current_round input_tokens notes parent_run_id assigned_bots].each do |extra|
      assert mcp(manager, 'update_translation_run', { translation_run_id: 'TR-001', status: 'approved', extra => 1 }).first, extra
    end
    # nobody else has the tool
    assert_empty tool_names(bot_connection('Judge', GrokBotConnection::SCOPES.keys - GrokBotConnection::MANAGER_ONLY_SCOPES)).grep(/update_translation_run/)
  end

  test 'BA-2.2 the app layer creates runs and otherwise moves them through their statuses' do
    run = make_run(text_content: make_verse(verse: '3'))
    assert_equal 'queued', run.status
    assert_equal 'in_progress', run.advance!('in_progress')[:status]
    run.add_tokens!('Translator', input_tokens: 10, output_tokens: 2)
    assert run.reload.started_at.present?
    assert_equal 10, run.token_counts.dig('Translator', 'input_tokens')
    # the dashboard (admin) is the other way in
    sign_in spec_admin
    put admin_translation_run_path(run), params: { translation_run: { status: 'rules_review', notes: 'Admin note.' } }
    assert_equal ['rules_review', 'Admin note.'], run.reload.values_at(:status, :notes)
    # and no MCP tool creates a run or moves one (the Manager's single outcome field aside)
    everything = bot_connection('Manager', GrokBotConnection::SCOPES.keys)
    assert_empty tool_names(everything).grep(/create_translation|advance|move|escalate|start_run/)
    assert_equal %w[update_translation_run], tool_names(everything).grep(/translation_run/) - %w[get_translation_run list_translation_runs]
  end

  test 'BA-3.1 many bots: a connection name is free text and carries no permission' do
    team = group('RL', 'Rules Checker', %w[governance])
    names = ['RL - Rules Bot Team #1', 'Totally unrelated name', 'JD - Judge', 'x' * 100]
    names.each { |n| assert_equal %w[get_corpus_sources get_rule get_workflow_rule list_rules list_workflow_rules], tool_names(GrokBotConnection.create!(name: n, bot_group: team)).sort, n }
    # a name that LOOKS like another group's code gives nothing from that group
    judges = group('JD', 'Judge', READS + %w[decision_trail_write])
    imposter = GrokBotConnection.create!(name: 'JD - Judge Team #9', bot_group: team)
    refute_includes tool_names(imposter), 'record_decision'
    assert_equal 'Rules Checker', imposter.acting_as
    assert_equal 'Judge', member(judges, 'Judge Team #1').acting_as
    # and a connection with no group at all still works on its own scopes, whatever it is called
    solo = GrokBotConnection.create!(name: 'RL - looks like a group but is not', scopes: %w[scripture])
    assert_equal %w[find_word_occurrences get_verses list_books list_sources search_verses], tool_names(solo).sort
    refute GrokBotConnection.new(name: 'x' * 101).valid?
  end

  test 'BA-3.2 a coded prefix names the permission set: Team #2 inherits what RL has, and so does everyone added later' do
    rl = group('RL', 'Rules Checker', READS + %w[decision_trail_write])
    one = member(rl, 'Rules Bot Team #1')
    two = member(rl, 'Rules Bot Team #2')
    assert_equal tool_names(one).sort, tool_names(two).sort
    assert_equal ['Rules Checker', 'Rules Checker'], [one.acting_as, two.acting_as]
    # the team writes under the group's role
    saved = mcp_data(two, 'record_decision', run_args(output_type: 'review'))['decision']
    assert_equal ['Rules Checker', 'RL - Rules Bot Team #2'], saved.values_at('bot_name', 'recorded_by')
    # changing the group changes every member on their next request, in both directions
    rl.update!(scopes: rl.scopes - %w[decision_trail_write])
    [one, two].each { |c| refute_includes tool_names(c), 'record_decision' }
    rl.update!(scopes: rl.scopes + %w[decision_trail_write])
    [one, two, member(rl, 'Rules Bot Team #3')].each { |c| assert_includes tool_names(c), 'record_decision' }
    # the admin dashboard is where groups are managed
    sign_in spec_admin
    get admin_bot_groups_path
    assert_response :success
    assert_select 'td .badge', text: 'RL'
    post admin_bot_groups_path, params: { bot_group: { code: 'tr', name: 'Translators', role: 'Translator', scopes: ['', 'scripture', 'decision_trail_write'] } }
    created = BotGroup.find_by!(code: 'TR')
    assert_equal ['Translator', %w[scripture decision_trail_write]], [created.role, created.scopes]
    post admin_grok_bot_connections_path, params: { grok_bot_connection: { name: 'TR - Translator Team #1', bot_group_id: created.id, enabled: '1', scopes: ['', 'claims'], bot_name: 'Judge' } }
    connection = GrokBotConnection.find_by!(name: 'TR - Translator Team #1')
    assert_equal [created, [], 'Translator'], [connection.bot_group, connection.scopes, connection.acting_as], 'the group wins over anything typed on the connection'
  end

  test 'BA-3.3 with teams, the bot of a team that wrote each Decision Trail row is kept' do
    tr = group('TR', 'Translator', READS + %w[decision_trail_write])
    one = member(tr, 'Translator Team #1')
    two = member(tr, 'Translator Team #2')
    a = mcp_data(one, 'record_decision', run_args(output_text: 'First.'))['decision']
    b = mcp_data(two, 'record_decision', run_args(output_text: 'Second.'))['decision']
    assert_equal ['TR - Translator Team #1', 'TR - Translator Team #2'], [a['recorded_by'], b['recorded_by']]
    assert_equal %w[Translator Translator], [a['bot_name'], b['bot_name']]
    listed = mcp_data(two, 'list_decisions', { translation_run_id: 'TR-001' })['decisions']
    assert_equal ['TR - Translator Team #1', 'TR - Translator Team #2'], listed.map { |d| d['recorded_by'] }
    assert_equal 'TR - Translator Team #1', mcp_data(two, 'get_decision', { decision_id: a['decision_id'] })['decision']['recorded_by']
    # set by the server: a bot cannot supply it, and the row cannot be edited afterwards, even if the connection is renamed
    assert mcp(one, 'record_decision', run_args(recorded_by: 'TR - Translator Team #2')).first
    one.update!(name: 'Renamed')
    assert_equal 'TR - Translator Team #1', DecisionTrail.find_by!(decision_id: a['decision_id']).recorded_by
    assert_db_rejects { DecisionTrail.connection.execute("UPDATE decision_trails SET recorded_by = 'x'") }
    sign_in spec_admin
    get admin_decision_trail_path(DecisionTrail.find_by!(decision_id: a['decision_id']))
    assert_response :success
    assert_includes response.body, 'TR - Translator Team #1'
  end

  test 'BA-4.1 Rules and Workflow Rules are not created via MCP: they are created in the UI' do
    sign_in spec_admin
    post admin_rules_path, params: { rule: { corpus_scope: 'Hebrew OT', rule_text: 'Created in the UI.', effective_date: Date.current, status: 'active' } }
    assert Rule.exists?(rule_text: 'Created in the UI.')
    post admin_workflow_rules_path, params: { workflow_rule: { category: 'routing', applies_to: 'Judge', corpus_scope: 'all', rule_text: 'Also in the UI.', effective_date: Date.current, status: 'active' } }
    assert WorkflowRule.exists?(rule_text: 'Also in the UI.')
    sign_out spec_admin
    sign_in spec_member
    assert_no_difference -> { Rule.count } do
      post admin_rules_path, params: { rule: { corpus_scope: 'Hebrew OT', rule_text: 'Sneaky.', effective_date: Date.current, status: 'active' } }
    end
    # and the only write tools on the MCP server have nothing to do with rules
    assert_equal WRITE_TOOLS.sort, LsvMcp::Server::TOOLS.select(&:writes?).map(&:tool_name).sort
  end

  test 'BA-4.2 UI records carry an active flag, so previous rules are kept as history and only the active one is served' do
    sign_in spec_admin
    post admin_rules_path, params: { rule: { corpus_scope: 'Hebrew OT', rule_id: 'R-HEB-020', rule_text: 'Version one.', effective_date: Date.current, status: 'active' } }
    v1 = Rule.find_by!(rule_id: 'R-HEB-020')
    put admin_rule_path(v1), params: { rule: { rule_text: 'Version two.', effective_date: Date.current, status: 'active' } }
    assert_equal [[1, false, 'retired'], [2, true, 'active']], Rule.where(rule_id: 'R-HEB-020').order(:version).pluck(:version, :active, :status)
    assert_equal 'Version one.', Rule.find_by!(rule_id: 'R-HEB-020', version: 1).rule_text, 'the previous rule text is kept'
    bot = bot_connection(nil, %w[governance])
    served = mcp_data(bot, 'list_rules', { corpus: 'Hebrew OT' })['rules'].select { |r| r['rule_id'] == 'R-HEB-020' }
    assert_equal ['Version two.'], served.map { |r| r['rule_text'] }
    draft_before = Rule.count
    post admin_rules_path, params: { rule: { corpus_scope: 'Hebrew OT', rule_id: 'R-HEB-021', rule_text: 'Still a draft.', effective_date: Date.current, status: 'draft' } }
    assert_equal draft_before + 1, Rule.count
    refute_includes mcp_data(bot, 'list_rules', { corpus: 'Hebrew OT' })['rules'].map { |r| r['rule_id'] }, 'R-HEB-021', 'a draft is not served'
    assert_db_rejects { Rule.connection.execute('DELETE FROM rules') }
  end
end
