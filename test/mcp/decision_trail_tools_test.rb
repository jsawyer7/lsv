require 'test_helper'

class DecisionTrailToolsTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    ActiveRecord::Base.connection.reset_pk_sequence!('translation_runs')
    @run = make_run(status: 'in_progress')
    @rule = Rule.publish_new!(corpus_scope: 'Hebrew OT', rule_text: 'Be literal.', effective_date: Date.current, status: 'active')
    @judge = bot('Judge', %w[decision_trail decision_trail_write])
    @lexicon = bot('Lexicon', %w[decision_trail decision_trail_write])
    @reader = GrokBotConnection.create!(name: 'Reader', scopes: %w[decision_trail])
  end

  def bot(name, scopes)
    GrokBotConnection.create!(name: name, bot_name: name, scopes: scopes)
  end

  def call(tool, connection, **args)
    r = tool.call(server_context: { connection: connection, remote_ip: '127.0.0.1' }, **args)
    [r, r.content.first[:text]]
  end

  def record(connection, **args)
    call(LsvMcp::Tools::RecordDecision, connection,
         **{ translation_run_id: @run.translation_run_id, round_number: 1, output_type: 'ruling', output_text: 'Ruling text.' }.merge(args))
  end

  test 'a bot records its own output, under the bot name of its connection' do
    response, text = record(@judge, rule_ids_cited: [@rule.rule_id], confidence: 'high')
    refute response.error?, text
    saved = JSON.parse(text)['decision']
    row = DecisionTrail.find_by!(decision_id: saved['decision_id'])
    assert_equal ['Judge', 1, 'ruling', 'Ruling text.', ['R-HEB-001'], 'high', @run.id],
                 row.values_at(:bot_name, :round_number, :output_type, :output_text, :rule_ids_cited, :confidence, :translation_run_id)
    assert_equal @run.translation_run_id, saved['translation_run_id']
    assert_equal 'Judge', saved['bot_name']
    assert_equal 'Judge', saved['recorded_by'], 'the connection name is recorded next to the role'
  end

  test 'a bot can never write as another bot: the bot name is not an input' do
    assert_equal %w[client_request_id confidence output_text output_type round_number rule_ids_cited translation_run_id], LsvMcp::Tools::RecordDecision.input_schema.to_h[:properties].keys.map(&:to_s).sort
    response, = record(@lexicon, output_type: 'word_file')
    assert_equal ['Lexicon'], DecisionTrail.pluck(:bot_name)
    assert_raises(ArgumentError) { LsvMcp::Tools::RecordDecision.new.run(translation_run_id: 'x', round_number: 1, output_type: 'draft', output_text: 'x', bot_name: 'Judge') }
    refute response.error?
  end

  test 'a connection without a bot name or without the write scope cannot write' do
    nameless = GrokBotConnection.new(name: 'X', scopes: %w[decision_trail_write])
    refute nameless.valid?
    assert_match(/bot name/i, nameless.errors.full_messages.to_sentence)
    legacy = GrokBotConnection.create!(name: 'Legacy', scopes: %w[decision_trail])
    response, text = record(legacy)
    assert response.error?
    assert_match(/not allowed/, text)
    assert_equal 0, DecisionTrail.count
    # a connection that lost its role (e.g. edited in the database) is refused too
    @judge.update_column(:bot_name, nil)
    response, text = record(@judge)
    assert response.error?
    assert_match(/no role/, text)
    assert_equal 0, DecisionTrail.count
  end

  test 'rejects unknown runs and runs that are not being worked on, bad cites and bad values; nothing is written' do
    assert record(@judge, translation_run_id: 'TR-404').first.error?
    %w[queued escalated approved rejected].each do |status|
      @run.update!(status: status)
      response, text = record(@judge)
      assert response.error?, status
      assert_match(/decisions can only be recorded/, text)
    end
    %w[in_progress rules_review judge_review].each do |status|
      @run.update!(status: status)
      refute record(@judge, round_number: 1).first.error?, status
    end
    assert_equal 3, DecisionTrail.count
    @run.update!(status: 'in_progress')
    baseline = DecisionTrail.count
    assert record(@judge, rule_ids_cited: ['R-HEB-999']).first.error?
    assert record(@judge, rule_ids_cited: ['bogus']).first.error?
    assert record(@judge, output_type: 'poem').first.error?
    assert record(@judge, confidence: 'certain').first.error?
    assert record(@judge, round_number: 0).first.error?
    assert record(@judge, round_number: 3).first.error?
    assert record(@judge, round_number: 2).first.error?, 'ahead of the run current round'
    assert record(@judge, output_text: '   ').first.error?
    assert_equal baseline, DecisionTrail.count
  end

  test 'an escalation entry can be recorded once a run is escalated, nothing else can' do
    @run.update!(status: 'escalated')
    manager = bot('Judge', %w[decision_trail_write])
    assert record(manager, output_type: 'ruling').first.error?
    response, text = record(manager, output_type: 'escalation', output_text: 'Packaged for Jeff.')
    refute response.error?, text
    assert_equal 'escalation', DecisionTrail.last.output_type
  end

  test 'the same bot may add several rows in a round and across rounds' do
    @run.update!(current_round: 2)
    2.times { |i| refute record(@judge, round_number: i + 1).first.error? }
    refute record(@judge, round_number: 1, output_text: 'Second ruling in round 1.').first.error?
    assert_equal 3, DecisionTrail.where(bot_name: 'Judge').count
  end

  test 'the audit log records the call without duplicating the full output' do
    text = 'long ' * 1000
    assert_difference -> { @judge.tool_calls.count }, 1 do
      record(@judge, output_text: text)
    end
    logged = @judge.tool_calls.order(:id).last
    assert_equal ['record_decision', 'ok'], [logged.tool_name, logged.status]
    assert_equal '[5000 chars]', logged.arguments['output_text']
    assert_equal @run.translation_run_id, logged.arguments['translation_run_id']
  end

  test 'a write that fails leaves nothing behind and is logged as an error' do
    record(@judge, output_type: 'poem')
    assert_equal 0, DecisionTrail.count
    assert_equal 'error', @judge.tool_calls.order(:id).last.status
  end

  test 'there is no tool to edit or delete a row, and the table refuses it anyway' do
    names = LsvMcp::Server::TOOLS.map(&:tool_name)
    assert_equal %w[get_decision list_decisions record_decision], names.grep(/decision/).sort
    assert_equal %w[record_decision update_translation_run write_final_verse], LsvMcp::Server::TOOLS.select(&:writes?).map(&:tool_name).sort
    _, text = record(@lexicon, output_type: 'word_file')
    id = JSON.parse(text)['decision']['decision_id']
    # even a Judge connection running code inside a write tool transaction cannot change Lexicon's row
    assert_raises(ActiveRecord::StatementInvalid) do
      LsvMcp::Tools::RecordDecision.send(:read_write) { DecisionTrail.where(decision_id: id).update_all(output_text: 'tampered') }
    end
    assert_raises(ActiveRecord::StatementInvalid) do
      LsvMcp::Tools::RecordDecision.send(:read_write) { DecisionTrail.where(decision_id: id).delete_all }
    end
    assert_equal 'Ruling text.', DecisionTrail.find_by!(decision_id: id).output_text
  end

  test 'record_decision is the only write tool: every other tool still runs read-only' do
    LsvMcp::Server::TOOLS.reject(&:writes?).each do |t|
      assert_raises(ActiveRecord::StatementInvalid, t.tool_name) do
        t.send(:read_only) { TranslationRun.create! }
      end
    end
    assert_equal 0, TranslationRun.where.not(id: @run.id).count
  end

  test 'bots read other bots outputs in the same run, in round then bot order, full text' do
    @run.update!(current_round: 2)
    record(@judge, round_number: 2, output_text: 'J2')
    record(@judge, round_number: 1, output_text: 'J1')
    record(@lexicon, round_number: 1, output_type: 'word_file', output_text: "L1 βίβλος\n" * 800)
    long = ("L1 βίβλος\n" * 800)
    data = JSON.parse(call(LsvMcp::Tools::ListDecisions, @reader, translation_run_id: 'tr-001').last)
    assert_equal [[1, 'Lexicon'], [1, 'Judge'], [2, 'Judge']], data['decisions'].map { |d| d.values_at('round_number', 'bot_name') }
    assert_equal long, data['decisions'].first['output_text']
    assert_equal [3, 3, false, 'in_progress'], data.values_at('total', 'count', 'has_more', 'run_status')
    assert_equal ['J1'], JSON.parse(call(LsvMcp::Tools::ListDecisions, @reader, translation_run_id: 'TR-001', bot_name: 'Judge', round_number: 1).last)['decisions'].map { |d| d['output_text'] }
    assert_equal ['Lexicon'], JSON.parse(call(LsvMcp::Tools::ListDecisions, @reader, translation_run_id: 'TR-001', output_type: 'word_file').last)['decisions'].map { |d| d['bot_name'] }
  end

  test 'listing is scoped to one run, pages, and rejects unknown runs' do
    other = make_run(text_content: make_verse(verse: '2'))
    @run.update!(current_round: 2)
    5.times { |i| record(@judge, round_number: (i % 2) + 1) }
    DecisionTrail.create!(translation_run: other, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'other run')
    page = JSON.parse(call(LsvMcp::Tools::ListDecisions, @reader, translation_run_id: @run.translation_run_id, limit: 2, offset: 2).last)
    assert_equal [5, 2, true, [1, 2]], [page['total'], page['count'], page['has_more'], page['decisions'].map { |d| d['round_number'] }]
    refute_includes page.to_s, 'other run'
    assert call(LsvMcp::Tools::ListDecisions, @reader, translation_run_id: 'TR-404').first.error?
  end

  test 'get_decision returns one entry exactly as recorded' do
    _, text = record(@judge, output_text: 'Exact — text.', rule_ids_cited: ['R-HEB-001'], confidence: 'low')
    id = JSON.parse(text)['decision']['decision_id']
    got = JSON.parse(call(LsvMcp::Tools::GetDecision, @reader, decision_id: id.downcase).last)['decision']
    assert_equal ['Judge', 'Exact — text.', ['R-HEB-001'], 'low', 'TR-001'], got.values_at('bot_name', 'output_text', 'rule_ids_cited', 'confidence', 'translation_run_id')
    assert call(LsvMcp::Tools::GetDecision, @reader, decision_id: 'DT-9999').first.error?
  end

  test 'reading needs the decision_trail scope, writing needs decision_trail_write' do
    writer_only = bot('Translator', %w[decision_trail_write])
    assert call(LsvMcp::Tools::ListDecisions, writer_only, translation_run_id: @run.translation_run_id).first.error?
    refute record(writer_only).first.error?
    scripture_only = GrokBotConnection.create!(name: 'S', scopes: %w[scripture])
    assert call(LsvMcp::Tools::ListDecisions, scripture_only, translation_run_id: @run.translation_run_id).first.error?
    assert call(LsvMcp::Tools::GetDecision, scripture_only, decision_id: 'DT-001').first.error?
    assert_equal %w[get_decision list_decisions], LsvMcp::Server.tools_for(@reader).map(&:tool_name).sort
    assert_equal %w[record_decision], LsvMcp::Server.tools_for(writer_only).map(&:tool_name)
  end

  test 'a disabled or unassigned connection cannot authenticate to write' do
    token = @judge.plain_token
    assert_equal @judge, GrokBotConnection.authenticate(token)
    @judge.update!(enabled: false)
    assert_nil GrokBotConnection.authenticate(token)
  end

  test 'no verse text is stored by the table: it has no verse or text_content columns' do
    assert_empty DecisionTrail.column_names.grep(/verse|text_content|unit/)
  end

  def blind_once
    original = DecisionTrail.method(:find_by)
    calls = 0
    # the loser's look-up ran just BEFORE the winner committed, so it saw nothing and went on to insert
    ->(*args, **kw) { (calls += 1) == 1 ? nil : original.call(*args, **kw) }
  end

  def winner
    @winner ||= DecisionTrail.create!(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling',
                                      output_text: 'Ruling text.', client_request_id: 'race-1')
  end

  test 'a retry that races the original (the validation loses) gets the winner row back, not an error' do
    winner
    response = nil
    DecisionTrail.stub(:find_by, blind_once) { response, = record(@judge, client_request_id: 'race-1') }
    refute response.error?, response.content.first[:text]
    got = JSON.parse(response.content.first[:text])
    assert_equal [true, winner.decision_id], [got['already_recorded'], got.dig('decision', 'decision_id')]
    assert_equal 1, DecisionTrail.count
  end

  test 'a retry that races the original (the database unique index loses) gets the winner row back, not an error' do
    winner
    # the validation passes (it ran before the winner committed) but the INSERT hits the unique index
    loser = DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling',
                              output_text: 'Ruling text.', client_request_id: 'race-1')
    loser.define_singleton_method(:save) { |*| raise ActiveRecord::RecordNotUnique, 'duplicate key value violates unique constraint' }
    response = nil
    DecisionTrail.stub(:new, loser) do
      DecisionTrail.stub(:find_by, blind_once) { response, = record(@judge, client_request_id: 'race-1') }
    end
    refute response.error?, response.content.first[:text]
    got = JSON.parse(response.content.first[:text])
    assert_equal [true, winner.decision_id], [got['already_recorded'], got.dig('decision', 'decision_id')]
    assert_equal 1, DecisionTrail.count
    # the database itself refuses the duplicate (this is what the index is for)
    raw = DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x', client_request_id: 'race-1', decision_id: 'DT-950')
    assert_raises(ActiveRecord::RecordNotUnique) { ActiveRecord::Base.transaction(requires_new: true) { raw.save!(validate: false) } }
  end

  test 'the retry look-up is never served from the per-request query cache' do
    tool = LsvMcp::Tools::RecordDecision.new
    entry = DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x', client_request_id: 'cache-1')
    ActiveRecord::Base.cache do
      assert_nil tool.send(:existing_write, entry), 'nothing there yet (this empty answer is now in the query cache)'
      # another connection commits the winner: a raw statement does not clear this connection's query cache
      ActiveRecord::Base.connection.execute("INSERT INTO decision_trails (decision_id, translation_run_id, bot_name, round_number, output_type, output_text, client_request_id) VALUES ('DT-970', #{@run.id}, 'Judge', 1, 'ruling', 'x', 'cache-1')")
      found = tool.send(:existing_write, entry)
      assert_equal 'DT-970', found&.decision_id, 'a stale cached "nothing" would make the retry fail instead of returning its row'
    end
  end

  test 'a rejected write does not use up a Decision Trail number' do
    ActiveRecord::Base.connection.reset_pk_sequence!('decision_trails')
    assert record(@judge, rule_ids_cited: ['R-HEB-999']).first.error?
    assert record(@judge, output_text: '   ').first.error?
    saved = JSON.parse(record(@judge).last)['decision']
    assert_equal 'DT-001', saved['decision_id']
  end

  # ---- teams: several bots share a role ---------------------------------------------------------

  # A team member: a free-text name and a role (the role normally comes from its group).
  def team_bot(label, role, scopes)
    GrokBotConnection.create!(name: label, bot_name: role, scopes: scopes)
  end

  test 'recorded_by is the connection name, set by the server, and shown by get_decision and list_decisions' do
    one = team_bot('RL - Rules Bot Team #1', 'Rules Checker', %w[decision_trail decision_trail_write])
    two = team_bot('RL - Rules Bot Team #2', 'Rules Checker', %w[decision_trail decision_trail_write])
    a = JSON.parse(record(one, output_type: 'review', output_text: 'One.').last)['decision']
    b = JSON.parse(record(two, output_type: 'review', output_text: 'Two.').last)['decision']
    assert_equal [['Rules Checker', 'RL - Rules Bot Team #1'], ['Rules Checker', 'RL - Rules Bot Team #2']],
                 [a, b].map { |d| d.values_at('bot_name', 'recorded_by') }
    got = JSON.parse(call(LsvMcp::Tools::GetDecision, @reader, decision_id: a['decision_id']).last)['decision']
    assert_equal 'RL - Rules Bot Team #1', got['recorded_by']
    listed = JSON.parse(call(LsvMcp::Tools::ListDecisions, @reader, translation_run_id: @run.translation_run_id).last)['decisions']
    assert_equal ['RL - Rules Bot Team #1', 'RL - Rules Bot Team #2'], listed.map { |d| d['recorded_by'] }
    refute_includes LsvMcp::Tools::RecordDecision.input_schema.to_h[:properties].keys.map(&:to_s), 'recorded_by'
    assert_raises(ArgumentError) { LsvMcp::Tools::RecordDecision.new.run(translation_run_id: 'x', round_number: 1, output_type: 'draft', output_text: 'x', recorded_by: 'Somebody') }
  end

  test 'teammates share the role\'s client_request_id space: the same id for different output is a clear error, a unique id never clashes' do
    one = team_bot('TR - Team #1', 'Translator', %w[decision_trail_write])
    two = team_bot('TR - Team #2', 'Translator', %w[decision_trail_write])
    first = JSON.parse(record(one, output_type: 'draft', output_text: 'Draft.', client_request_id: 'same-id').last)['decision']
    clash, text = record(two, output_type: 'draft', output_text: 'A different draft.', client_request_id: 'same-id')
    assert clash.error?
    assert_match(/already used for a different output/, text)
    assert_equal 1, DecisionTrail.count
    assert_equal 'TR - Team #1', DecisionTrail.sole.recorded_by, 'nothing from the second bot was written'
    ok, = record(two, output_type: 'draft', output_text: 'A different draft.', client_request_id: SecureRandom.uuid)
    refute ok.error?
    assert_equal [first['decision_id'], 2], [DecisionTrail.order(:id).first.decision_id, DecisionTrail.count]
  end

  test 'recorded_by is bounded and never blank in the database' do
    row = DecisionTrail.create!(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x', recorded_by: 'x' * 100)
    assert_equal 100, row.recorded_by.length
    refute DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x', recorded_by: 'x' * 101).valid?
    assert_nil DecisionTrail.create!(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'old row').recorded_by
    assert_db_rejects do
      DecisionTrail.connection.execute("INSERT INTO decision_trails (decision_id, translation_run_id, bot_name, round_number, output_type, output_text, rule_ids_cited, recorded_by) " \
                                       "VALUES ('DT-900', #{@run.id}, 'Judge', 1, 'ruling', 'x', '{}', '   ')")
    end
  end
end
