require 'test_helper'

# A whole Translation Run over the real /mcp endpoint: each bot speaks with its own token.
class McpTranslationRunFlowTest < ActionDispatch::IntegrationTest
  self.fixture_table_names = []

  VERSE = 'בְּרֵאשִׁית בָּרָא אֱלֹהִים'.freeze

  setup do
    ActiveRecord::Base.connection.reset_pk_sequence!('translation_runs')
    ActiveRecord::Base.connection.reset_pk_sequence!('decision_trails')
    @verse = make_verse(content: VERSE)
    @run = make_run(text_content: @verse, assigned_bots: %w[Translator Rules\ Checker Judge Manager])
    # Bots read runs and the whole trail and append their own output. Only the Manager can touch a run (its outcome) or the final verse.
    scopes = %w[translation_runs decision_trail decision_trail_write]
    @tokens = {}
    ['Translator', 'Rules Checker', 'Judge'].each do |name|
      @tokens[name] = GrokBotConnection.create!(name: name, bot_name: name, scopes: scopes).plain_token
    end
    @tokens['Manager'] = GrokBotConnection.create!(name: 'Manager', bot_name: 'Manager', scopes: scopes + %w[translation_runs_write verse_write]).plain_token
  end

  def rpc(as, method, params = nil)
    post '/mcp', params: { jsonrpc: '2.0', id: 1, method: method, params: params }.compact.to_json,
                 headers: { 'Content-Type' => 'application/json', 'Accept' => 'application/json, text/event-stream',
                            'MCP-Protocol-Version' => '2025-06-18', 'Authorization' => "Bearer #{@tokens.fetch(as)}" }
    JSON.parse(response.body)
  end

  def tool(as, name, args = {})
    reply = rpc(as, 'tools/call', { name: name, arguments: args })
    return [true, reply['error']] unless reply['result']

    text = reply['result']['content'].first['text']
    [reply['result']['isError'], (JSON.parse(text) rescue text)]
  end

  # What the app (or an admin on the dashboard) does: bots cannot move a run through these statuses.
  def app_moves(run, status, **attrs)
    run.update!({ status: status }.merge(attrs))
  end

  def outcome(as, to, **extra)
    tool(as, 'update_translation_run', { translation_run_id: 'TR-001', status: to }.merge(extra))
  end

  def decide(as, type, text, round: 1, **extra)
    tool(as, 'record_decision', { translation_run_id: 'TR-001', round_number: round, output_type: type, output_text: text }.merge(extra))
  end

  test 'the app moves a verse through its statuses, the bots record their work, and the Manager records the outcome and the final verse' do
    app_moves(@run, 'in_progress', started_at: Time.current)
    refute decide('Translator', 'draft', 'Draft one.', confidence: 'medium').first
    app_moves(@run, 'rules_review')
    refute decide('Rules Checker', 'review', 'Complies.').first
    app_moves(@run, 'judge_review')
    refute decide('Judge', 'ruling', 'Approved.', confidence: 'high').first

    # the Judge cannot approve its own ruling: it has no such tool
    err, = outcome('Judge', 'approved')
    assert err
    assert_equal 'judge_review', @run.reload.status

    err, got = outcome('Manager', 'approved')
    refute err, got
    assert_equal 'approved', got['translation_run']['status']

    err, fin = tool('Manager', 'write_final_verse', { translation_run_id: 'TR-001', verse_text: 'In beginning God created' })
    refute err, fin
    assert_equal 'In beginning God created', TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction
    assert_equal VERSE, TextContent.unscoped.find(@verse.id).content

    _, run = tool('Judge', 'get_translation_run', { translation_run_id: 'TR-001' })
    assert_equal({}, run['translation_run']['token_counts'], 'bots report no tokens: that is the app layer')
    # every bot reads the whole trail of the run, whoever wrote it
    ['Translator', 'Rules Checker', 'Judge', 'Manager'].each do |reader|
      _, trail = tool(reader, 'list_decisions', { translation_run_id: 'TR-001' })
      assert_equal [['Translator', 'draft'], ['Rules Checker', 'review'], ['Judge', 'ruling']], trail['decisions'].map { |d| d.values_at('bot_name', 'output_type') }, reader
    end
    refute_includes run.to_json, VERSE
    refute_includes run.to_json, 'In beginning God created'
  end

  test 'two failed rounds are escalated by the app, and a challenge starts as a new row' do
    app_moves(@run, 'in_progress')
    app_moves(@run, 'rules_review')
    app_moves(@run, 'in_progress', current_round: 2)
    app_moves(@run, 'judge_review')
    refute decide('Judge', 'ruling', 'Rejected twice.', round: 2).first
    app_moves(@run, 'escalated')
    err, = decide('Manager', 'escalation', 'x')
    assert err, 'Manager is not a Decision Trail author'
    refute decide('Judge', 'escalation', 'Packaged for Jeff.', round: 2).first
    err, = outcome('Manager', 'approved')
    assert err, 'an escalated run is Jeff\'s: the Manager cannot approve it'
    assert_equal 'escalated', @run.reload.status
    assert_equal 1, TranslationRun.count

    challenge = make_run(text_content: @verse, run_type: 'challenge', parent_run: @run)
    _, got = tool('Judge', 'get_translation_run', { translation_run_id: challenge.translation_run_id })
    assert_equal ['challenge', 'TR-001', 'queued', 1], got['translation_run'].values_at('run_type', 'parent_run_id', 'status', 'current_round')
  end

  test 'over the wire not even the Manager can change anything but the outcome, and no bot can write as another bot' do
    app_moves(@run, 'judge_review')
    refute decide('Judge', 'ruling', 'ok').first
    [{ parent_run_id: 'TR-002' }, { current_round: 2 }, { run_type: 'original' }, { notes: 'x' }, { assigned_bots: ['Judge'] },
     { corpus: 'Quran' }, { input_tokens: 5 }, { token_bot: 'Translator' }].each do |extra|
      err, = outcome('Manager', 'approved', **extra)
      assert err, extra.to_s
    end
    err, = tool('Manager', 'update_translation_run', { translation_run_id: 'TR-001', status: 'in_progress' })
    assert err
    assert_equal ['judge_review', 1, nil, 'original', {}], @run.reload.values_at(:status, :current_round, :parent_run_id, :run_type, :token_counts)
    err, = decide('Judge', 'ruling', 'x', bot_name: 'Translator')
    assert err
    err, = decide('Judge', 'ruling', 'x', recorded_by: 'Somebody Else')
    assert err
  end

  test 'there is no way over MCP to create, delete or re-parent a run' do
    %w[create_translation_run delete_translation_run destroy_translation_run update_parent_run set_parent_run create_challenge new_translation_run].each do |name|
      assert_nil rpc('Manager', 'tools/call', { name: name, arguments: { translation_run_id: 'TR-001', parent_run_id: 'TR-001' } })['result'], name
    end
    assert_equal 1, TranslationRun.count
  end

  test 'only the Manager connection sees the two run/verse write tools; every bot reads runs' do
    names = ->(who) { rpc(who, 'tools/list')['result']['tools'].map { |t| t['name'] } }
    assert_includes names.call('Manager'), 'write_final_verse'
    assert_includes names.call('Manager'), 'update_translation_run'
    ['Translator', 'Rules Checker', 'Judge'].each do |b|
      refute_includes names.call(b), 'write_final_verse'
      refute_includes names.call(b), 'update_translation_run'
      %w[get_translation_run list_translation_runs list_decisions get_decision record_decision].each { |t| assert_includes names.call(b), t }
    end
  end

  test 'a disabled connection can no longer update runs' do
    app_moves(@run, 'judge_review')
    refute decide('Judge', 'ruling', 'ok').first
    GrokBotConnection.find_by!(bot_name: 'Manager').update!(enabled: false)
    rpc('Manager', 'tools/call', { name: 'update_translation_run', arguments: { translation_run_id: 'TR-001', status: 'approved' } })
    assert_response :unauthorized
    assert_equal 'judge_review', @run.reload.status
  end
end
