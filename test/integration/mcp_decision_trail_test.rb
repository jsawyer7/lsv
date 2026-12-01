require 'test_helper'

# End to end over the real /mcp endpoint: bots write their own decisions and read each other's.
class McpDecisionTrailTest < ActionDispatch::IntegrationTest
  self.fixture_table_names = []

  setup do
    ActiveRecord::Base.connection.reset_pk_sequence!('translation_runs')
    @run = make_run(status: 'in_progress', assigned_bots: %w[Translator Judge])
    @judge = GrokBotConnection.create!(name: 'Judge bot', bot_name: 'Judge', scopes: %w[decision_trail decision_trail_write])
    @translator = GrokBotConnection.create!(name: 'Translator bot', bot_name: 'Translator', scopes: %w[decision_trail decision_trail_write])
    @tokens = { judge: @judge.plain_token, translator: @translator.plain_token }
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

  def draft_args(**o)
    { translation_run_id: 'TR-001', round_number: 1, output_type: 'draft', output_text: 'Draft.' }.merge(o)
  end

  test 'tools/list shows the write tool with honest annotations' do
    tools = rpc(:judge, 'tools/list')['result']['tools']
    assert_equal %w[get_decision list_decisions record_decision], tools.map { |t| t['name'] }.sort
    ann = tools.find { |t| t['name'] == 'record_decision' }['annotations']
    assert_equal [false, false, false], ann.values_at('readOnlyHint', 'destructiveHint', 'idempotentHint')
    props = tools.find { |t| t['name'] == 'record_decision' }['inputSchema']['properties'].keys
    refute_includes props, 'bot_name'
  end

  test 'two bots write through MCP; each reads the other; rows carry the right bot' do
    error, data = tool(:translator, 'record_decision', draft_args(output_text: 'Translator draft.'))
    refute error, data
    assert_equal 'Translator', data['decision']['bot_name']
    error, = tool(:judge, 'record_decision', draft_args(output_type: 'ruling', output_text: 'Judge ruling.', confidence: 'medium'))
    refute error

    _, listing = tool(:judge, 'list_decisions', { translation_run_id: 'TR-001' })
    assert_equal [['Translator', 'Translator draft.'], ['Judge', 'Judge ruling.']], listing['decisions'].map { |d| d.values_at('bot_name', 'output_text') }
    _, listing = tool(:translator, 'list_decisions', { translation_run_id: 'TR-001', bot_name: 'Judge' })
    assert_equal ['Judge ruling.'], listing['decisions'].map { |d| d['output_text'] }
  end

  test 'a bot that supplies a bot_name is refused and nothing is written' do
    error, = tool(:translator, 'record_decision', draft_args(bot_name: 'Judge'))
    assert error
    assert_equal 0, DecisionTrail.count
    error, = tool(:translator, 'record_decision', draft_args(decision_id: 'DT-001', created_at: '2020-01-01'))
    assert error
    assert_equal 0, DecisionTrail.count
  end

  test 'there is no way to edit or delete through MCP' do
    tool(:judge, 'record_decision', draft_args)
    %w[update_decision delete_decision edit_decision remove_decision override_decision update_decision_trail].each do |name|
      reply = rpc(:judge, 'tools/call', { name: name, arguments: { decision_id: 'DT-001', output_text: 'x' } })
      assert_nil reply['result'], name
    end
    assert_equal 'Draft.', DecisionTrail.first.output_text
    assert_equal 1, DecisionTrail.count
  end

  test 'invalid writes are refused over the wire' do
    [draft_args(translation_run_id: 'TR-404'), draft_args(output_type: 'poem'), draft_args(round_number: 'one'), draft_args(output_text: ''),
     draft_args(rule_ids_cited: ['R-HEB-999']), { round_number: 1 }].each do |args|
      error, = tool(:judge, 'record_decision', args)
      assert error, args.to_s
    end
    assert_equal 0, DecisionTrail.count
    @run.update!(status: 'approved')
    assert tool(:judge, 'record_decision', draft_args).first
    assert_equal 0, DecisionTrail.count
  end

  test 'unauthenticated or disabled connections cannot write' do
    post '/mcp', params: { jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'record_decision', arguments: draft_args } }.to_json,
                 headers: { 'Content-Type' => 'application/json', 'Accept' => 'application/json, text/event-stream' }
    assert_response :unauthorized
    @judge.update!(enabled: false)
    rpc(:judge, 'tools/call', { name: 'record_decision', arguments: draft_args })
    assert_response :unauthorized
    assert_equal 0, DecisionTrail.count
  end
end
