require 'test_helper'

# Teams of bots over the real /mcp endpoint: each bot has its own token, the permissions come from its group.
class McpBotGroupTest < ActionDispatch::IntegrationTest
  self.fixture_table_names = []

  READS = %w[scripture governance book_briefs decision_trail translation_runs].freeze

  setup do
    ActiveRecord::Base.connection.reset_pk_sequence!('translation_runs')
    ActiveRecord::Base.connection.reset_pk_sequence!('decision_trails')
    @run = make_run(status: 'in_progress')
    @rule = Rule.publish_new!(corpus_scope: 'Hebrew OT', rule_text: 'Be literal.', effective_date: Date.current, status: 'active')
    @rl = BotGroup.create!(code: 'RL', name: 'Rules Bots', role: 'Rules Checker', scopes: READS + %w[decision_trail_write])
    @mg = BotGroup.create!(code: 'MG', name: 'Managers', role: 'Manager', scopes: READS + %w[translation_runs_write verse_write])
    @one = GrokBotConnection.create!(name: 'RL - Rules Bot Team #1', bot_group: @rl)
    @two = GrokBotConnection.create!(name: 'RL - Rules Bot Team #2', bot_group: @rl)
    @manager = GrokBotConnection.create!(name: 'MG - Manager', bot_group: @mg)
  end

  def rpc_as(connection, method, params = nil)
    post '/mcp', params: { jsonrpc: '2.0', id: 1, method: method, params: params }.compact.to_json,
                 headers: { 'Content-Type' => 'application/json', 'Accept' => 'application/json, text/event-stream',
                            'MCP-Protocol-Version' => '2025-06-18', 'Authorization' => "Bearer #{connection.plain_token}" }
    JSON.parse(response.body)
  end

  def tools(connection)
    rpc_as(connection, 'tools/list')['result']['tools'].map { |t| t['name'] }.sort
  end

  def call_tool(connection, name, args = {})
    reply = rpc_as(connection, 'tools/call', { name: name, arguments: args })
    return [true, reply['error']] unless reply['result']

    text = reply['result']['content'].first['text']
    [reply['result']['isError'], (JSON.parse(text) rescue text)]
  end

  def record(connection, **extra)
    call_tool(connection, 'record_decision', { translation_run_id: 'TR-001', round_number: 1, output_type: 'review', output_text: 'Complies.' }.merge(extra))
  end

  test 'every member of a group lists the same tools, each with its own token' do
    assert_equal tools(@one), tools(@two)
    assert_includes tools(@one), 'record_decision'
    refute_includes tools(@one), 'update_translation_run'
    assert_includes tools(@manager), 'update_translation_run'
    assert_includes tools(@manager), 'write_final_verse'
    refute_includes tools(@manager), 'record_decision'
    refute_equal @one.plain_token, @two.plain_token
    # a token authenticates its own connection only: disabling one member leaves the other untouched
    @one.update!(enabled: false)
    rpc_as(@one, 'tools/list')
    assert_response :unauthorized
    assert_includes tools(@two), 'record_decision'
    assert_response :success
  end

  test 'team members write under the group role and their own name, and the audit log tells them apart' do
    err, got = record(@one)
    refute err, got
    assert_equal ['Rules Checker', 'RL - Rules Bot Team #1'], got['decision'].values_at('bot_name', 'recorded_by')
    err, got = record(@two, round_number: 1, output_text: 'Also complies.')
    refute err, got
    assert_equal ['Rules Checker', 'RL - Rules Bot Team #2'], got['decision'].values_at('bot_name', 'recorded_by')
    assert_equal ['RL - Rules Bot Team #1', 'RL - Rules Bot Team #2'], DecisionTrail.order(:id).pluck(:recorded_by)
    assert_equal 1, @one.tool_calls.where(tool_name: 'record_decision').count
    assert_equal 1, @two.tool_calls.where(tool_name: 'record_decision').count
    # both read both rows
    [@one, @two, @manager].each do |c|
      _, listed = call_tool(c, 'list_decisions', { translation_run_id: 'TR-001' })
      assert_equal 2, listed['total'], c.name
    end
  end

  test 'a group change takes effect on the very next request, for every member' do
    assert_includes tools(@one), 'record_decision'
    @rl.update!(scopes: READS)
    [@one, @two].each do |c|
      refute_includes tools(c), 'record_decision'
      err, = record(c)
      assert err
    end
    assert_equal 0, DecisionTrail.count
    @rl.update!(scopes: READS + %w[decision_trail_write])
    refute record(@one).first
    # changing the role changes who the rows are recorded as
    @rl.update!(role: 'Judge')
    err, got = record(@two, output_type: 'ruling', output_text: 'Ruled.')
    refute err, got
    assert_equal 'Judge', got['decision']['bot_name']
  end

  test 'in a group the connection\'s own leftovers can never widen access' do
    @one.update_columns(scopes: GrokBotConnection::SCOPES.keys, bot_name: 'Judge') # e.g. old rows edited in the database
    assert_equal tools(@two), tools(@one)
    assert_equal 'Rules Checker', @one.reload.acting_as
    err, got = record(@one)
    refute err, got
    assert_equal 'Rules Checker', got['decision']['bot_name']
  end

  test 'the Manager of a group can record an outcome and write the final verse, nobody else in the team can' do
    @run.update!(status: 'judge_review')
    DecisionTrail.create!(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'Approved.')
    err, = call_tool(@one, 'update_translation_run', { translation_run_id: 'TR-001', status: 'approved' })
    assert err
    err, got = call_tool(@manager, 'update_translation_run', { translation_run_id: 'TR-001', status: 'approved' })
    refute err, got
    err, got = call_tool(@manager, 'write_final_verse', { translation_run_id: 'TR-001', verse_text: 'In beginning God created' })
    refute err, got
    err, = call_tool(@two, 'write_final_verse', { translation_run_id: 'TR-001', verse_text: 'x' })
    assert err
    assert_equal 'In beginning God created', TextContent.unscoped.find(@run.text_content_id).lsv_literal_reconstruction
  end

  test 'a group with no scopes gives its members no tools, and a group member with no role cannot write' do
    empty = BotGroup.create!(code: 'EM', name: 'Empty')
    c = GrokBotConnection.create!(name: 'EM - nothing', bot_group: empty)
    assert_empty tools(c)
    readers = BotGroup.create!(code: 'RD', name: 'Readers', scopes: READS)
    reader = GrokBotConnection.create!(name: 'RD - Reader', bot_group: readers)
    assert_includes tools(reader), 'list_decisions'
    refute_includes tools(reader), 'record_decision'
    assert_equal 'Be literal.', call_tool(reader, 'list_rules', { corpus: 'Hebrew OT' }).last['rules'].first['rule_text']
  end
end
