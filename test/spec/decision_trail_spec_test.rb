require 'test_helper'

# One test per line of the "LSV Decision Trail" spec. IDs match docs/spec_checklist.md.
class DecisionTrailSpecTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  BOTS = ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge'].freeze
  TYPES = %w[word_file context_note draft review ruling escalation].freeze

  setup do
    ActiveRecord::Base.connection.reset_pk_sequence!('translation_runs')
    ActiveRecord::Base.connection.reset_pk_sequence!('decision_trails')
    @verse = make_verse
    @run = make_run(text_content: @verse, status: 'in_progress', current_round: 2, assigned_bots: ['Translator', 'Rules Checker', 'Judge'])
    @rule = Rule.publish_new!(corpus_scope: 'Hebrew OT', rule_text: 'Be literal.', effective_date: Date.current, status: 'active')
    @wr = WorkflowRule.publish_new!(category: 'routing', applies_to: 'all', corpus_scope: 'all', rule_text: 'Route.', effective_date: Date.current, status: 'active')
    @writers = BOTS.to_h { |b| [b, bot_connection(b, %w[decision_trail decision_trail_write])] }
  end

  def entry(**a)
    DecisionTrail.create!({ translation_run: @run, bot_name: 'Translator', round_number: 1, output_type: 'draft', output_text: 'A draft.' }.merge(a))
  end

  def record(bot, **a)
    mcp(@writers[bot], 'record_decision', { translation_run_id: @run.translation_run_id, round_number: 1, output_type: 'draft', output_text: 'Output.' }.merge(a))
  end

  def blocked(&block)
    assert_raises(ActiveRecord::StatementInvalid, ActiveRecord::ReadOnlyRecord) { ActiveRecord::Base.transaction(requires_new: true, &block) }
  end

  test 'DT-0.1 there is ONE Decision Trail table, not one per bot' do
    tables = ApplicationRecord.connection.tables.grep(/decision|trail/)
    assert_equal ['decision_trails'], tables
    BOTS.each { |b| entry(bot_name: b) }
    assert_equal BOTS.sort, DecisionTrail.distinct.pluck(:bot_name).sort
  end

  test 'DT-0.2 bot_name and output_type distinguish each bot contribution' do
    assert_equal BOTS, DecisionTrail::BOTS
    assert_equal TYPES, DecisionTrail::OUTPUT_TYPES
    pairs = { 'Lexicon' => 'word_file', 'Book Owner' => 'context_note', 'Translator' => 'draft', 'Rules Checker' => 'review', 'Judge' => 'ruling' }
    pairs.each { |bot, type| entry(bot_name: bot, output_type: type) }
    assert_equal pairs.to_a.sort, DecisionTrail.pluck(:bot_name, :output_type).sort
    entry(bot_name: 'Judge', output_type: 'escalation')
    assert_equal 6, DecisionTrail.count
  end

  test 'DT-1.1 the Decision Trail table lives in Operations' do
    sign_in spec_admin
    get admin_decision_trails_path
    assert_response :success
    assert_equal ['Translation Runs', 'Decision Trail'], menu_items('Operations')
    assert_select "li.menu-item.active a[href='#{admin_decision_trails_path}']"
    assert_empty menu_items('Data Tables') & ['Decision Trail']
  end

  test 'DT-1.2 every bot output per round is stored so a verse can be audited end to end' do
    entry(bot_name: 'Lexicon', output_type: 'word_file', output_text: 'Words.')
    entry(bot_name: 'Translator', output_text: 'Draft 1.')
    entry(bot_name: 'Rules Checker', output_type: 'review', output_text: 'Review 1.')
    entry(bot_name: 'Judge', output_type: 'ruling', output_text: 'Ruling 1.', round_number: 1)
    entry(bot_name: 'Translator', output_text: 'Draft 2.', round_number: 2)
    sign_in spec_admin
    get admin_translation_run_path(@run)
    assert_response :success
    %w[Words. Draft\ 1. Review\ 1. Ruling\ 1. Draft\ 2.].each { |t| assert_match(/#{Regexp.escape(t)}/, response.body) }
    assert_equal @verse.id, @run.text_content_id, 'the run leads to the verse'
    reader = bot_connection(nil, %w[decision_trail])
    all = mcp_data(reader, 'list_decisions', { translation_run_id: @run.translation_run_id })
    assert_equal 5, all['total']
    assert_equal [1, 1, 1, 1, 2], all['decisions'].map { |d| d['round_number'] }
  end

  test 'DT-2.1 decision_id is a stable DT-001 id' do
    ids = 3.times.map { entry.decision_id }
    assert_equal %w[DT-001 DT-002 DT-003], ids
    refute DecisionTrail.new(decision_id: 'DT-1', translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x').valid?
    assert_raises(ActiveRecord::StatementInvalid) { DecisionTrail.new(decision_id: 'XX-001', translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x').save!(validate: false) }
    assert DecisionTrail.connection.indexes(:decision_trails).any? { |i| i.columns == ['decision_id'] && i.unique }
  end

  test 'DT-2.2 translation_run_id is a foreign key to Translation Runs' do
    assert DecisionTrail.connection.foreign_keys(:decision_trails).any? { |fk| fk.to_table == 'translation_runs' && fk.column == 'translation_run_id' }
    assert_raises(ActiveRecord::InvalidForeignKey) { DecisionTrail.new(decision_id: 'DT-900', translation_run_id: 0, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x').save!(validate: false) }
    assert_equal @run, entry.translation_run
    assert mcp(@writers['Judge'], 'record_decision', { translation_run_id: 'TR-404', round_number: 1, output_type: 'ruling', output_text: 'x' }).first
  end

  test 'DT-2.3 bot_name is Lexicon, Book Owner, Translator, Rules Checker or Judge' do
    BOTS.each { |b| assert entry(bot_name: b).persisted?, b }
    %w[Manager Wizard].each { |b| refute DecisionTrail.new(translation_run: @run, bot_name: b, round_number: 1, output_type: 'draft', output_text: 'x').valid?, b }
    assert_match(/Lexicon.*Book Owner.*Translator.*Rules Checker.*Judge/m, check_constraints(DecisionTrail))
    BOTS.each do |b|
      error, data = record(b)
      refute error, data
      assert_equal b, data['decision']['bot_name'], 'the bot name comes from the connection'
    end
  end

  test 'DT-2.4 round_number is an integer within the run rounds' do
    assert_equal :integer, DecisionTrail.columns_hash['round_number'].type
    assert entry(round_number: 1).persisted?
    assert entry(round_number: 2).persisted?
    [0, 3, -1].each { |n| refute DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: n, output_type: 'draft', output_text: 'x').valid?, n.to_s }
    round_one_run = make_run(text_content: make_verse(verse: '2'), status: 'in_progress')
    ahead = DecisionTrail.new(translation_run: round_one_run, bot_name: 'Judge', round_number: 2, output_type: 'draft', output_text: 'x')
    refute ahead.valid?
    assert_match(/ahead of the run's current round/, ahead.errors.full_messages.to_sentence)
    assert record('Judge', round_number: 3).first
    assert_match(/round_number >= 1/, check_constraints(DecisionTrail))
  end

  test 'DT-2.5 output_type is word_file, context_note, draft, review, ruling or escalation' do
    TYPES.each { |t| assert entry(output_type: t).persisted?, t }
    %w[poem note].each { |t| refute DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: t, output_text: 'x').valid?, t }
    assert_match(/word_file.*context_note.*draft.*review.*ruling.*escalation/m, check_constraints(DecisionTrail))
    assert record('Judge', output_type: 'poem').first
  end

  test 'DT-2.6 output_text stores the bot full output exactly (up to the 200,000-character cap)' do
    text = "βίβλος — בְּרֵאשִׁית\n  indented line\n" * 2000
    assert_equal :text, DecisionTrail.columns_hash['output_text'].type
    assert_equal text, entry(output_text: text).reload.output_text
    error, data = record('Judge', output_text: text)
    refute error
    assert_equal text, mcp_data(bot_connection(nil, %w[decision_trail]), 'get_decision', { decision_id: data['decision']['decision_id'] })['decision']['output_text']
    assert entry(output_text: 'a' * 200_000).persisted?
    refute DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'draft', output_text: 'a' * 200_001).valid?
    refute DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'draft', output_text: ' ').valid?

    # Jeff's ruling: an output over the cap is rejected with an error, never truncated
    before = DecisionTrail.count
    error, message = record('Judge', output_text: 'a' * 200_001)
    assert error
    assert_match(/200000|too long|maximum/i, message.to_s)
    assert_equal before, DecisionTrail.count, 'nothing is stored, not even a cut-off copy'
    # the tool itself refuses (not only the JSON-schema layer), and says nothing was recorded
    response = LsvMcp::Tools::RecordDecision.call(server_context: { connection: @writers['Judge'], remote_ip: '127.0.0.1' },
                                                  translation_run_id: @run.translation_run_id, round_number: 1, output_type: 'draft', output_text: 'a' * 200_001)
    assert response.error?
    assert_match(/never truncated/, response.content.first[:text])
    assert_equal before, DecisionTrail.count
    # exactly at the cap is stored in full over MCP
    data = mcp_data(@writers['Judge'], 'record_decision', { translation_run_id: @run.translation_run_id, round_number: 1, output_type: 'draft', output_text: 'b' * 200_000 })
    assert_equal 200_000, DecisionTrail.find_by!(decision_id: data['decision']['decision_id']).output_text.length
  end

  test 'DT-2.7 rule_ids_cited is the list of rule IDs the bot referenced' do
    assert DecisionTrail.columns_hash['rule_ids_cited'].array
    row = entry(rule_ids_cited: [@rule.rule_id, @wr.rule_id, 'r-heb-001'])
    assert_equal %w[R-HEB-001 WR-001], row.reload.rule_ids_cited
    assert_equal [], entry.rule_ids_cited
    refute DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'draft', output_text: 'x', rule_ids_cited: ['R-HEB-999']).valid?
    error, data = record('Judge', rule_ids_cited: ['R-HEB-001', 'WR-001'])
    refute error
    assert_equal %w[R-HEB-001 WR-001], data['decision']['rule_ids_cited']
    assert record('Judge', rule_ids_cited: ['R-HEB-999']).first
  end

  test 'DT-2.8 confidence is high, medium or low where applicable' do
    %w[high medium low].each { |c| assert_equal c, entry(confidence: c).confidence }
    assert_nil entry.confidence
    refute DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'draft', output_text: 'x', confidence: 'certain').valid?
    assert DecisionTrail.columns_hash['confidence'].null
    assert_match(/high.*medium.*low/m, check_constraints(DecisionTrail))
    assert_nil record('Lexicon', output_type: 'word_file').last['decision']['confidence']
    assert_equal 'high', record('Judge', output_type: 'ruling', confidence: 'high').last['decision']['confidence']
  end

  test 'DT-2.9 created_at is recorded (and there is no updated_at)' do
    row = entry
    assert_equal :datetime, DecisionTrail.columns_hash['created_at'].type
    refute DecisionTrail.columns_hash['created_at'].null
    assert_in_delta Time.current.to_f, row.reload.created_at.to_f, 5
    refute_includes DecisionTrail.column_names, 'updated_at'
    assert_match(/\d{4}-\d\d-\d\dT/, record('Judge').last['decision']['created_at'])
  end

  test 'DT-3.1 many rows per run, ordered by round and bot' do
    entry(round_number: 2, bot_name: 'Judge', output_type: 'ruling')
    entry(round_number: 1, bot_name: 'Judge', output_type: 'ruling')
    entry(round_number: 1, bot_name: 'Lexicon', output_type: 'word_file')
    entry(round_number: 2, bot_name: 'Translator')
    entry(round_number: 1, bot_name: 'Rules Checker', output_type: 'review')
    entry(round_number: 1, bot_name: 'Book Owner', output_type: 'context_note')
    entry(round_number: 1, bot_name: 'Translator')
    other = make_run(text_content: make_verse(verse: '2'), status: 'in_progress')
    entry(translation_run: other)
    expected = [[1, 'Lexicon'], [1, 'Book Owner'], [1, 'Translator'], [1, 'Rules Checker'], [1, 'Judge'], [2, 'Translator'], [2, 'Judge']]
    assert_equal expected, @run.decision_trails.in_order.pluck(:round_number, :bot_name)
    listed = mcp_data(bot_connection(nil, %w[decision_trail]), 'list_decisions', { translation_run_id: @run.translation_run_id })
    assert_equal expected, listed['decisions'].map { |d| d.values_at('round_number', 'bot_name') }
    assert_equal 7, listed['total']
  end

  test 'DT-3.2 no verse text is stored here: the table has no verse columns and bots are told to keep verses in Text Contents' do
    assert_empty DecisionTrail.column_names.grep(/verse|text_content|unit|content/)
    assert_match(/Do not paste\s+verse text/, LsvMcp::Tools::RecordDecision.description.gsub(/\s+/, ' ').sub('Do not paste verse', 'Do not paste verse'))
    refute_includes @verse.content, 'Draft'
    assert_equal @verse.content, TextContent.unscoped.find(@verse.id).content
  end

  test 'DT-4.1 decision_id is immutable' do
    row = entry
    assert_raises(ActiveRecord::ReadOnlyRecord) { row.update!(decision_id: 'DT-999') }
    blocked { DecisionTrail.where(id: row.id).update_all(decision_id: 'DT-999') }
    blocked { row.update_column(:decision_id, 'DT-999') }
    assert_equal "DT-#{format('%03d', row.id)}", DecisionTrail.find(row.id).decision_id
  end

  test 'DT-4.2 the table is append-only' do
    row = entry
    assert AppendOnlyTable.installed?('decision_trails')
    assert_equal 2, DecisionTrail.connection.select_values("SELECT tgname FROM pg_trigger WHERE tgrelid = 'decision_trails'::regclass AND NOT tgisinternal").size
    entry
    assert_equal 2, DecisionTrail.count, 'inserting new rows is how the trail grows'
    blocked { DecisionTrail.connection.execute("UPDATE decision_trails SET output_text = 'x'") }
    assert_equal 'A draft.', DecisionTrail.find(row.id).output_text
  end

  test 'DT-4.3 rows are never updated or deleted' do
    row = entry
    assert_raises(ActiveRecord::ReadOnlyRecord) { row.update(output_text: 'changed') }
    refute row.destroy
    assert_raises(ActiveRecord::RecordNotDestroyed) { row.destroy! }
    blocked { DecisionTrail.where(id: row.id).update_all(output_text: 'x') }
    blocked { DecisionTrail.where(id: row.id).delete_all }
    blocked { DecisionTrail.connection.execute('DELETE FROM decision_trails') }
    blocked { DecisionTrail.connection.execute('TRUNCATE decision_trails') }
    blocked { TranslationRun.where(id: @run.id).delete_all }
    assert_equal ['A draft.', 1], [DecisionTrail.find(row.id).output_text, DecisionTrail.count]
  end

  test 'DT-5.1 bots write their own outputs via MCP' do
    BOTS.each do |bot|
      error, data = record(bot, output_text: "#{bot} says hello.")
      refute error, data
      assert_equal [bot, "#{bot} says hello."], data['decision'].values_at('bot_name', 'output_text')
    end
    assert_equal BOTS.sort, DecisionTrail.pluck(:bot_name).sort
    assert_equal ['record_decision'], tool_names(@writers['Judge']).grep(/record/)
    read_only = bot_connection('Judge', %w[decision_trail])
    assert mcp(read_only, 'record_decision', { translation_run_id: 'TR-001', round_number: 1, output_type: 'draft', output_text: 'x' }).first
    assert_equal 5, DecisionTrail.count
  end

  test 'DT-5.2 a bot reads Decision Trail rows only for runs assigned to it; the Manager and bot-less admin tokens read all (Jeff)' do
    record('Translator', output_text: 'Translator draft.')
    record('Rules Checker', output_type: 'review', output_text: 'Checker review.')
    # other bots of the SAME (assigned) run are readable, in workflow order
    judge = @writers['Judge']
    seen = mcp_data(judge, 'list_decisions', { translation_run_id: @run.translation_run_id })['decisions']
    assert_equal ['Translator draft.', 'Checker review.'], seen.map { |d| d['output_text'] }
    one = mcp_data(judge, 'get_decision', { decision_id: seen.first['decision_id'] })['decision']
    assert_equal 'Translator', one['bot_name']
    only = mcp_data(judge, 'list_decisions', { translation_run_id: @run.translation_run_id, bot_name: 'Rules Checker' })['decisions']
    assert_equal ['Rules Checker'], only.map { |d| d['bot_name'] }
    assert_equal ['Translator', 'Rules Checker', 'Judge'], @run.assigned_bots

    # another run, assigned only to Lexicon
    other = make_run(text_content: make_verse(verse: '2'), status: 'in_progress', assigned_bots: ['Lexicon'])
    secret = DecisionTrail.create!(translation_run: other, bot_name: 'Lexicon', round_number: 1, output_type: 'word_file', output_text: 'Private lexicon notes.')

    # an assigned bot reads it ...
    assert_equal ['Private lexicon notes.'], mcp_data(@writers['Lexicon'], 'list_decisions', { translation_run_id: other.translation_run_id })['decisions'].map { |d| d['output_text'] }
    # ... a bot that is not assigned to it never does (list or get), and the answer leaks nothing
    [@writers['Judge'], @writers['Translator'], @writers['Book Owner']].each do |bot|
      error, text = mcp(bot, 'list_decisions', { translation_run_id: other.translation_run_id })
      assert error
      assert_match(/not assigned to you/, text)
      refute_match(/Private lexicon/, text)
      error, text = mcp(bot, 'get_decision', { decision_id: secret.decision_id })
      assert error
      refute_match(/Private lexicon/, text)
    end
    # and the Lexicon bot cannot read the first run, which it is not assigned to
    assert mcp(@writers['Lexicon'], 'list_decisions', { translation_run_id: @run.translation_run_id }).first
    assert mcp(@writers['Lexicon'], 'get_decision', { decision_id: seen.first['decision_id'] }).first
    refute_includes @run.assigned_bots, 'Lexicon'

    # the Manager routes and reports, so it reads every run
    manager = bot_connection('Manager', %w[decision_trail])
    assert_equal 1, mcp_data(manager, 'list_decisions', { translation_run_id: other.translation_run_id })['decisions'].size
    assert_equal 2, mcp_data(manager, 'list_decisions', { translation_run_id: @run.translation_run_id })['decisions'].size
    assert mcp_data(manager, 'get_decision', { decision_id: secret.decision_id })['decision']
    # a token with no bot identity (Jeff / admin) reads everything; admins also read it all in the dashboard
    reader = bot_connection(nil, %w[decision_trail])
    assert_equal 1, mcp_data(reader, 'list_decisions', { translation_run_id: other.translation_run_id })['decisions'].size
    sign_in spec_admin
    get admin_decision_trail_path(secret)
    assert_response :success
  end

  test 'DT-5.3 a bot can never edit or delete another bot row, nor write as another bot' do
    lex = mcp_data(@writers['Lexicon'], 'record_decision', { translation_run_id: @run.translation_run_id, round_number: 1, output_type: 'word_file', output_text: 'Lexicon words.' })['decision']
    judge = @writers['Judge']
    %w[update_decision delete_decision edit_decision remove_decision override_decision].each do |name|
      assert mcp(judge, name, { decision_id: lex['decision_id'], output_text: 'tampered' }).first, name
    end
    error, = mcp(judge, 'record_decision', { translation_run_id: @run.translation_run_id, round_number: 1, output_type: 'draft', output_text: 'x', bot_name: 'Lexicon' })
    assert error, 'bot_name is not an input'
    assert_equal 1, DecisionTrail.count
    assert_equal 'Lexicon words.', DecisionTrail.sole.output_text
    blocked { LsvMcp::Tools::RecordDecision.send(:read_write) { DecisionTrail.where(decision_id: lex['decision_id']).update_all(output_text: 'x') } }
    blocked { LsvMcp::Tools::RecordDecision.send(:read_write) { DecisionTrail.where(decision_id: lex['decision_id']).delete_all } }
  end

  test 'DT-6.1 every read and write goes through MCP (the dashboard only reads)' do
    entry
    routes_for('decision_trail').each { |verb, path| assert_equal 'GET', verb[/GET/].to_s, "#{verb} #{path}" if path.start_with?('/admin') }
    assert_empty routes_for('decision_trail').reject { |_, p| p.start_with?('/admin') }
    sign_in spec_admin
    base = '/admin/decision_trails'
    assert_raises(ActionController::RoutingError) { post base, params: { decision_trail: { output_text: 'x' } } }
    assert_raises(ActionController::RoutingError) { put "#{base}/#{DecisionTrail.first.id}", params: { decision_trail: { output_text: 'x' } } }
    assert_raises(ActionController::RoutingError) { delete "#{base}/#{DecisionTrail.first.id}" }
    sign_out spec_admin
    error, = record('Judge')
    refute error
  end

  test 'DT-6.2 nothing may be cached (server side): no-store and no validators on reads and writes' do
    record('Judge')
    no_cache_headers!
    mcp_data(@writers['Judge'], 'list_decisions', { translation_run_id: @run.translation_run_id })
    no_cache_headers!
    assert_match(/Read-only|append-only/i, LsvMcp::Tools::ListDecisions.description + LsvMcp::Tools::GetDecision.description)
  end

  # ---- Jeff's rulings (client Q&A): retries and revision history ------------------------------------

  def tr_args(**a)
    { translation_run_id: @run.translation_run_id, round_number: 1, output_type: 'draft', output_text: 'Draft.' }.merge(a)
  end

  test 'DT-7.1 client_request_id is an optional column of the Decision Trail and an input of record_decision' do
    col = DecisionTrail.columns_hash['client_request_id']
    assert_equal [:string, 100, true], [col.type, col.limit, col.null]
    assert_includes LsvMcp::Tools::RecordDecision.input_schema.to_h[:properties].keys.map(&:to_s), 'client_request_id'
    refute_includes LsvMcp::Tools::RecordDecision.input_schema.to_h[:required].map(&:to_s), 'client_request_id'
    data = mcp_data(@writers['Judge'], 'record_decision', tr_args(client_request_id: '  req-1  '))
    assert_equal 'req-1', data['decision']['client_request_id']
    assert_equal 'req-1', DecisionTrail.find_by!(decision_id: data['decision']['decision_id']).client_request_id
    assert_equal 'req-1', mcp_data(@writers['Judge'], 'get_decision', { decision_id: data['decision']['decision_id'] })['decision']['client_request_id']
    # without an id (or a blank one) the write works as before and has no retry protection
    2.times { mcp_data(@writers['Judge'], 'record_decision', tr_args(client_request_id: '   ')) }
    2.times { mcp_data(@writers['Judge'], 'record_decision', tr_args) }
    assert_equal 4, DecisionTrail.where(client_request_id: nil).count
    assert mcp(@writers['Judge'], 'record_decision', tr_args(client_request_id: 'x' * 101)).first
    refute DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'draft', output_text: 'x', client_request_id: 'x' * 101).valid?
    assert_db_rejects do
      DecisionTrail.connection.execute("INSERT INTO decision_trails (decision_id, translation_run_id, bot_name, round_number, output_type, output_text, client_request_id) " \
                                       "VALUES ('DT-900', #{@run.id}, 'Judge', 1, 'draft', 'x', '  ')")
    end
  end

  test 'DT-7.2 client_request_id is unique per (translation_run_id, bot_name, round_number, client_request_id)' do
    index = DecisionTrail.connection.indexes(:decision_trails).find { |i| i.columns == %w[translation_run_id bot_name round_number client_request_id] }
    assert index&.unique, 'a unique index on exactly those four columns'
    first = entry(client_request_id: 'k1')
    dup = DecisionTrail.new(translation_run: @run, bot_name: 'Translator', round_number: 1, output_type: 'draft', output_text: 'again', client_request_id: 'k1')
    refute dup.valid?
    # the database refuses it even with validations skipped
    assert_db_rejects { dup.decision_id = 'DT-901'; dup.save!(validate: false) }
    assert_equal 1, DecisionTrail.where(client_request_id: 'k1').count
    # each dimension of the key makes it a different write
    assert entry(client_request_id: 'k1', bot_name: 'Judge').persisted?, 'another bot'
    assert entry(client_request_id: 'k1', round_number: 2).persisted?, 'another round'
    other_run = make_run(text_content: make_verse(verse: '2'), status: 'in_progress')
    assert entry(client_request_id: 'k1', translation_run: other_run).persisted?, 'another run'
    assert entry(client_request_id: 'k2').persisted?, 'another id'
    assert_equal 5, DecisionTrail.count
    assert first.readonly?
  end

  test 'DT-7.3 a retry of the same write returns the existing row instead of creating a duplicate' do
    translator = @writers['Translator']
    first = mcp_data(translator, 'record_decision', tr_args(client_request_id: 'req-A', output_text: 'Translator draft.', confidence: 'high', rule_ids_cited: [@rule.rule_id]))
    assert_equal false, first['already_recorded']
    again = mcp_data(translator, 'record_decision', tr_args(client_request_id: 'req-A', output_text: 'Translator draft.', confidence: 'high', rule_ids_cited: [@rule.rule_id.downcase]))
    assert_equal true, again['already_recorded']
    assert_equal first['decision'], again['decision'], 'the very same row, unchanged'
    assert_equal 1, DecisionTrail.count
    # a retry still works after the run has moved on (the first answer was lost), and writes nothing
    @run.update!(status: 'approved')
    late = mcp_data(translator, 'record_decision', tr_args(client_request_id: 'req-A', output_text: 'Translator draft.', confidence: 'high', rule_ids_cited: [@rule.rule_id]))
    assert_equal [true, first['decision']['decision_id']], [late['already_recorded'], late['decision']['decision_id']]
    assert mcp(translator, 'record_decision', tr_args(client_request_id: 'req-NEW')).first, 'a new write is still refused on a closed run'
    @run.update!(status: 'in_progress')
    # the same id with a DIFFERENT output is not a retry: refused, nothing changed
    error, text = mcp(translator, 'record_decision', tr_args(client_request_id: 'req-A', output_text: 'Something else entirely.'))
    assert error
    assert_match(/already used for a different output/, text)
    assert_equal ['Translator draft.'], DecisionTrail.pluck(:output_text)
    # the table stays append-only: still one row, never touched
    assert_equal 1, DecisionTrail.count
    # scoped by bot, round and run
    assert mcp_data(@writers['Judge'], 'record_decision', tr_args(client_request_id: 'req-A', output_text: 'Translator draft.'))['already_recorded'] == false
    assert mcp_data(translator, 'record_decision', tr_args(client_request_id: 'req-A', round_number: 2))['already_recorded'] == false
    assert_equal 3, DecisionTrail.count
  end

  # ---- history of Text Contents.lsv_literal_reconstruction ----

  def finalize_as_manager(text, run: @run)
    run.update!(status: 'approved') unless run.status == 'approved'
    mcp(@manager ||= bot_connection('Manager', %w[verse_write]), 'write_final_verse', { translation_run_id: run.translation_run_id, verse_text: text })
  end

  test 'DT-8.1 before the Manager overwrites lsv_literal_reconstruction the previous value is saved with text_content_id, old value, replaced_at and the replacing run' do
    cols = TextContentRevision.columns_hash
    assert_equal %w[id previous_value replaced_at text_content_id translation_run_id].sort, cols.keys.sort
    assert_equal [:uuid, :text, :datetime, :integer], cols.values_at('text_content_id', 'previous_value', 'replaced_at', 'translation_run_id').map(&:type)
    cols.each_value { |c| refute c.null, c.name }
    fks = TextContentRevision.connection.foreign_keys(:text_content_revisions).map(&:to_table)
    assert_equal %w[text_contents translation_runs], fks.sort

    error, first = finalize_as_manager('First approved verse')
    refute error, first
    assert_equal 0, TextContentRevision.count, 'the first write replaces nothing, so there is nothing to keep'
    assert_equal [true, false, nil], first.values_at('written', 'previous_value_saved', 'revision_id')

    later = make_run(text_content: @verse, run_type: 'challenge', parent_run: @run, status: 'approved')
    error, second = finalize_as_manager('Second approved verse', run: later)
    refute error, second
    revision = TextContentRevision.sole
    assert_equal [@verse.id, 'First approved verse', later.id], [revision.text_content_id, revision.previous_value, revision.translation_run_id]
    assert_in_delta Time.current, revision.replaced_at, 10
    assert_equal [true, revision.id], second.values_at('previous_value_saved', 'revision_id')
    assert_equal 'Second approved verse', TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction

    # writing the same text again replaces nothing
    finalize_as_manager('Second approved verse', run: later)
    assert_equal 1, TextContentRevision.count
    # the old value and the new one are saved or lost together
    TextContentRevision.stub(:create!, ->(*) { raise ActiveRecord::StatementInvalid, 'boom' }) do
      error, = finalize_as_manager('Third approved verse', run: later)
      assert error
    end
    assert_equal 'Second approved verse', TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction
    assert_equal 1, TextContentRevision.count
    # the audit log still keeps verse text out
    refute_match(/approved verse/, @manager.tool_calls.where(tool_name: 'write_final_verse').pluck(:arguments).to_json)
  end

  test 'DT-8.2 Text Contents holds only the current approved verse; the history table is the append-only record of earlier ones' do
    finalize_as_manager('Verse v1')
    later = make_run(text_content: @verse, run_type: 'challenge', parent_run: @run, status: 'approved')
    finalize_as_manager('Verse v2', run: later)
    third = make_run(text_content: @verse, run_type: 'challenge', parent_run: later, status: 'approved')
    finalize_as_manager('Verse v3', run: third)

    assert_equal 'Verse v3', TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction
    assert_equal ['Verse v1', 'Verse v2'], TextContentRevision.where(text_content_id: @verse.id).order(:id).pluck(:previous_value)
    assert_equal [later.id, third.id], TextContentRevision.order(:id).pluck(:translation_run_id)
    assert_empty TextContent.column_names.grep(/revision|history|previous/), 'no history columns on Text Contents'

    revision = TextContentRevision.first
    assert revision.readonly?
    assert_raises(ActiveRecord::ReadOnlyRecord) { revision.update(previous_value: 'tampered') }
    refute revision.destroy
    assert AppendOnlyTable.installed?('text_content_revisions')
    assert_db_rejects { TextContentRevision.connection.execute("UPDATE text_content_revisions SET previous_value = 'x'") }
    assert_db_rejects { TextContentRevision.connection.execute('DELETE FROM text_content_revisions') }
    assert_db_rejects { TextContentRevision.connection.execute('TRUNCATE text_content_revisions') }
    refute TextContent.unscoped.find(@verse.id).destroy, 'a verse with history is never destroyed'
    assert_equal ['Verse v1', 'Verse v2'], TextContentRevision.order(:id).pluck(:previous_value)
    # bots have no tool to read or change the history, and the history table is not an Operations table
    refute_includes tool_names(@writers['Judge']), 'get_text_content_revisions'
  end
end
