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
    scopes = %w[translation_runs translation_runs_write decision_trail decision_trail_write]
    @tokens = {}
    ['Translator', 'Rules Checker', 'Judge'].each do |name|
      @tokens[name] = GrokBotConnection.create!(name: name, bot_name: name, scopes: scopes).plain_token
    end
    @tokens['Manager'] = GrokBotConnection.create!(name: 'Manager', bot_name: 'Manager', scopes: scopes + %w[verse_write]).plain_token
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

  def status(as, to, **extra)
    tool(as, 'update_translation_run', { translation_run_id: 'TR-001', status: to }.merge(extra))
  end

  def decide(as, type, text, round: 1, **extra)
    tool(as, 'record_decision', { translation_run_id: 'TR-001', round_number: round, output_type: type, output_text: text }.merge(extra))
  end

  test 'a verse goes from queued to approved and the Manager writes the final verse' do
    refute status('Manager', 'in_progress', input_tokens: 10, output_tokens: 2).first
    refute decide('Translator', 'draft', 'Draft one.', confidence: 'medium').first
    refute status('Translator', 'rules_review', input_tokens: 500, output_tokens: 120).first
    refute decide('Rules Checker', 'review', 'Complies.').first
    refute status('Rules Checker', 'judge_review', input_tokens: 300, output_tokens: 60).first
    refute decide('Judge', 'ruling', 'Approved.', confidence: 'high').first
    err, got = status('Judge', 'approved', input_tokens: 200, output_tokens: 30)
    refute err, got
    assert_equal 'approved', got['translation_run']['status']

    err, fin = tool('Manager', 'write_final_verse', { translation_run_id: 'TR-001', verse_text: 'In beginning God created' })
    refute err, fin
    assert_equal 'In beginning God created', TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction
    assert_equal VERSE, TextContent.unscoped.find(@verse.id).content

    _, run = tool('Judge', 'get_translation_run', { translation_run_id: 'TR-001' })
    counts = run['translation_run']['token_counts']
    assert_equal({ 'Manager' => 10, 'Translator' => 500, 'Rules Checker' => 300, 'Judge' => 200 }, counts.transform_values { |c| c['input_tokens'] })
    _, trail = tool('Manager', 'list_decisions', { translation_run_id: 'TR-001' })
    assert_equal [['Translator', 'draft'], ['Rules Checker', 'review'], ['Judge', 'ruling']], trail['decisions'].map { |d| d.values_at('bot_name', 'output_type') }
    refute_includes run.to_json, VERSE
    refute_includes run.to_json, 'In beginning God created'
  end

  test 'two failed rounds escalate to Jeff, and a challenge starts as a new row' do
    status('Manager', 'in_progress')
    status('Translator', 'rules_review')
    status('Rules Checker', 'in_progress')
    assert_equal 2, @run.reload.current_round
    status('Translator', 'rules_review')
    status('Rules Checker', 'judge_review')
    _, got = status('Judge', 'in_progress')
    assert_equal ['escalated', true], [got['translation_run']['status'], got['auto_escalated']]
    err, = decide('Manager', 'escalation', 'x')
    assert err, 'Manager is not a Decision Trail author'
    refute decide('Judge', 'escalation', 'Packaged for Jeff.').first
    assert_equal 1, TranslationRun.count

    challenge = make_run(text_content: @verse, run_type: 'challenge', parent_run: @run)
    _, got = tool('Judge', 'get_translation_run', { translation_run_id: challenge.translation_run_id })
    assert_equal ['challenge', 'TR-001', 'queued', 1], got['translation_run'].values_at('run_type', 'parent_run_id', 'status', 'current_round')
    assert_equal 'escalated', @run.reload.status
  end

  test 'over the wire a bot cannot change forbidden fields, set the round, or write as another bot' do
    [{ parent_run_id: 'TR-002' }, { current_round: 2 }, { run_type: 'original' }, { notes: 'x' }, { assigned_bots: ['Judge'] }, { corpus: 'Quran' }].each do |extra|
      err, = status('Translator', 'in_progress', **extra)
      assert err, extra.to_s
    end
    assert_equal ['queued', 1, nil, 'original'], @run.reload.values_at(:status, :current_round, :parent_run_id, :run_type)
    err, = tool('Judge', 'update_translation_run', { translation_run_id: 'TR-001', input_tokens: 5, token_bot: 'Translator' })
    assert err
    err, = decide('Judge', 'ruling', 'x', bot_name: 'Translator')
    assert err
    assert_equal({}, @run.reload.token_counts)
  end

  test 'there is no way over MCP to create, delete or re-parent a run' do
    %w[create_translation_run delete_translation_run destroy_translation_run update_parent_run set_parent_run create_challenge new_translation_run].each do |name|
      assert_nil rpc('Judge', 'tools/call', { name: name, arguments: { translation_run_id: 'TR-001', parent_run_id: 'TR-001' } })['result'], name
    end
    assert_equal 1, TranslationRun.count
  end

  test 'only the Manager connection sees write_final_verse' do
    names = ->(who) { rpc(who, 'tools/list')['result']['tools'].map { |t| t['name'] } }
    assert_includes names.call('Manager'), 'write_final_verse'
    ['Translator', 'Rules Checker', 'Judge'].each { |b| refute_includes names.call(b), 'write_final_verse' }
    %w[get_translation_run list_translation_runs update_translation_run].each { |t| assert_includes names.call('Judge'), t }
  end

  test 'a disabled connection can no longer update runs' do
    GrokBotConnection.find_by!(bot_name: 'Judge').update!(enabled: false)
    rpc('Judge', 'tools/call', { name: 'update_translation_run', arguments: { translation_run_id: 'TR-001', status: 'in_progress' } })
    assert_response :unauthorized
    assert_equal 'queued', @run.reload.status
  end
end
