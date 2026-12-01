require 'test_helper'

# End-to-end over the real /mcp endpoint: bots can read Book Briefs and Corpus Sources and cannot write.
class McpGovernanceTest < ActionDispatch::IntegrationTest
  self.fixture_table_names = []

  setup do
    @connection = GrokBotConnection.create!(name: 'Bot', scopes: %w[book_briefs governance])
    @token = @connection.plain_token
    heb = Language.unscoped.create!(code: 'hbo', name: 'Hebrew')
    @wlc = Source.unscoped.create!(code: 'MT_WLC', name: 'WLC', language: heb)
    @book = Book.unscoped.create!(code: 'GEN', std_name: 'Genesis')
    @cs = CorpusSource.publish_new!(corpus: 'Hebrew OT', source: @wlc, effective_date: Date.current, status: 'active')
    @bb = BookBrief.publish_new!(book: @book, corpus: 'Hebrew OT', brief_text: 'Origins.', effective_date: Date.current, status: 'active')
  end

  def rpc(method, params = nil)
    post '/mcp', params: { jsonrpc: '2.0', id: 1, method: method, params: params }.compact.to_json,
                 headers: { 'Content-Type' => 'application/json', 'Accept' => 'application/json, text/event-stream',
                            'MCP-Protocol-Version' => '2025-06-18', 'Authorization' => "Bearer #{@token}" }
    JSON.parse(response.body)
  end

  def tool(name, args = {})
    result = rpc('tools/call', { name: name, arguments: args })['result']
    text = result['content'].first['text']
    data = begin
      JSON.parse(text)
    rescue JSON::ParserError
      text
    end
    [result['isError'], data]
  end

  test 'a connection with these scopes sees exactly the six read tools, all read-only' do
    tools = rpc('tools/list')['result']['tools']
    assert_equal %w[get_book_brief get_corpus_sources get_rule get_workflow_rule list_rules list_workflow_rules], tools.map { |t| t['name'] }.sort
    tools.each do |t|
      assert_equal true, t['annotations']['readOnlyHint']
      assert_equal false, t['annotations']['destructiveHint']
    end
  end

  test 'only the three sanctioned tools can write, and none can edit or delete' do
    assert_equal %w[record_decision update_translation_run write_final_verse], LsvMcp::Server::TOOLS.select(&:writes?).map(&:tool_name).sort
    LsvMcp::Server::TOOLS.reject(&:writes?).each do |t|
      assert t.annotations_value.read_only_hint, "#{t.tool_name} must be read-only"
      refute_match(/\A(create|update|delete|set|write|save|add|remove|override|publish|retire|record)_/, t.tool_name)
    end
    LsvMcp::Server::TOOLS.reject { |t| t.tool_name == 'update_translation_run' }.each { |t| refute_match(/update|delete|edit|remove|override|retire/, t.tool_name) }
    assert_nil rpc('tools/call', { name: 'update_book_brief', arguments: {} })['result']
    assert_equal 1, BookBrief.count
  end

  test 'corpus sources over MCP: only the requested corpus, live after an admin change' do
    CorpusSource.publish_new!(corpus: 'Greek NT', source: Source.unscoped.create!(code: 'GRK_SBLGNT', name: 'SBL', language: Language.unscoped.create!(code: 'grc', name: 'Greek')),
                              effective_date: Date.current, status: 'active')
    error, data = tool('get_corpus_sources', { corpus: 'Hebrew OT' })
    refute error
    assert_equal %w[MT_WLC], data['sources'].map { |s| s['source'] }

    @cs.publish_version!(effective_date: Date.current, status: 'active')
    _, data = tool('get_corpus_sources', { corpus: 'Hebrew OT' })
    assert_equal 2, data['sources'].first['version']
    error, = tool('get_corpus_sources', { corpus: 'Bible' })
    assert error
  end

  test 'book briefs over MCP: active version only, by id or by book and corpus, live after an admin change' do
    _, data = tool('get_book_brief', { book_brief_id: 'BB-001' })
    assert_equal ['Origins.', 1], data['book_brief'].values_at('brief_text', 'version')
    @bb.publish_version!(brief_text: 'Revised.', effective_date: Date.current, status: 'active')
    _, data = tool('get_book_brief', { book: 'GEN', corpus: 'Hebrew OT' })
    assert_equal ['Revised.', 2], data['book_brief'].values_at('brief_text', 'version')
    draft = BookBrief.active_for('BB-001').publish_version!(brief_text: 'DRAFT', effective_date: Date.current, status: 'draft')
    _, data = tool('get_book_brief', { book_brief_id: 'BB-001' })
    assert_equal 2, data['book_brief']['version']
    refute_includes data.to_s, draft.brief_text
    BookBrief.active_for('BB-001').retire!
    error, = tool('get_book_brief', { book_brief_id: 'BB-001' })
    assert error
  end

  test 'rules over MCP: get by id, list by corpus, live after an admin change, no writes' do
    rule = Rule.publish_new!(corpus_scope: 'Hebrew OT', rule_text: 'Be literal.', effective_date: Date.current, status: 'active')
    Rule.publish_new!(corpus_scope: 'Quran', rule_text: 'Quran only.', effective_date: Date.current, status: 'active')
    error, data = tool('get_rule', { rule_id: 'R-HEB-001' })
    refute error
    assert_equal ['Hebrew OT', 1, 'Be literal.'], data['rule'].values_at('corpus_scope', 'version', 'rule_text')
    rule.publish_version!(rule_text: 'Be literal v2.', effective_date: Date.current, status: 'active')
    _, data = tool('list_rules', { corpus: 'Hebrew OT' })
    assert_equal [['R-HEB-001', 2]], data['rules'].map { |r| r.values_at('rule_id', 'version') }
    refute_includes data.to_s, 'Quran only'
    assert tool('get_rule', { rule_id: 'R-NOPE-1' }).first
    assert_nil rpc('tools/call', { name: 'update_rule', arguments: { rule_id: 'R-HEB-001', rule_text: 'x' } })['result']
    assert_equal 3, Rule.count
  end

  test 'workflow rules over MCP: for the bot plus all, filters, live, no writes' do
    wr = WorkflowRule.publish_new!(category: 'judge_behavior', applies_to: 'Judge', corpus_scope: 'all', rule_text: 'Judge rule.', effective_date: Date.current, status: 'active')
    WorkflowRule.publish_new!(category: 'routing', applies_to: 'all', corpus_scope: 'all', rule_text: 'All rule.', effective_date: Date.current, status: 'active')
    WorkflowRule.publish_new!(category: 'routing', applies_to: 'Manager', corpus_scope: 'Quran', rule_text: 'Manager rule.', effective_date: Date.current, status: 'active')
    error, data = tool('list_workflow_rules', { applies_to: 'Judge' })
    refute error
    assert_equal %w[WR-001 WR-002], data['workflow_rules'].map { |r| r['rule_id'] }
    wr.publish_version!(rule_text: 'Judge v2.', effective_date: Date.current, status: 'active')
    _, data = tool('get_workflow_rule', { rule_id: 'WR-001' })
    assert_equal [2, 'Judge v2.'], data['workflow_rule'].values_at('version', 'rule_text')
    _, data = tool('list_workflow_rules', { applies_to: 'Manager', corpus: 'Quran', category: 'routing' })
    assert_equal %w[WR-002 WR-003], data['workflow_rules'].map { |r| r['rule_id'] }
    assert tool('list_workflow_rules', { applies_to: 'Judge', category: 'bogus' }).first
    assert_nil rpc('tools/call', { name: 'update_workflow_rule', arguments: { rule_id: 'WR-001', rule_text: 'x' } })['result']
    assert_equal 4, WorkflowRule.count
  end

  test 'a connection without the scopes cannot see or call them' do
    @connection.update!(scopes: %w[scripture])
    names = rpc('tools/list')['result']['tools'].map { |t| t['name'] }
    refute_includes names, 'get_book_brief'
    refute_includes names, 'get_corpus_sources'
    refute_includes names, 'get_rule'
    refute_includes names, 'list_rules'
    refute_includes names, 'get_workflow_rule'
    refute_includes names, 'list_workflow_rules'
    assert_nil rpc('tools/call', { name: 'get_corpus_sources', arguments: { corpus: 'Quran' } })['result']
  end

  test 'both scopes are offered when an admin configures a connection' do
    assert_includes GrokBotConnection::SCOPES.keys, 'book_briefs'
    assert_includes GrokBotConnection::SCOPES.keys, 'governance'
  end
end
