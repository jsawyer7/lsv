require 'test_helper'

class GetCorpusSourcesTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @connection = GrokBotConnection.create!(name: 'Bot', scopes: %w[governance])
    heb = Language.unscoped.create!(code: 'hbo', name: 'Hebrew')
    grc = Language.unscoped.create!(code: 'grc', name: 'Greek')
    @wlc = Source.unscoped.create!(code: 'MT_WLC', name: 'WLC', language: heb)
    @sbl = Source.unscoped.create!(code: 'GRK_SBLGNT', name: 'SBLGNT', language: grc)
    @row = CorpusSource.publish_new!(corpus: 'Hebrew OT', source: @wlc, effective_date: Date.current, status: 'active')
    CorpusSource.publish_new!(corpus: 'Greek NT', source: @sbl, effective_date: Date.current, status: 'active')
  end

  def call_tool(connection = @connection, **args)
    response = LsvMcp::Tools::GetCorpusSources.call(server_context: { connection: connection, remote_ip: '127.0.0.1' }, **args)
    [response, response.content.first[:text]]
  end

  test 'returns only the active bindings of the requested corpus, never other corpora' do
    response, text = call_tool(corpus: 'Hebrew OT')
    refute response.error?
    data = JSON.parse(text)
    assert_equal 1, data['count']
    assert_equal %w[MT_WLC], data['sources'].map { |s| s['source'] }
    assert_equal({ 'corpus_sources_id' => 'CS-001', 'source' => 'MT_WLC', 'source_name' => 'WLC', 'language' => 'hbo',
                   'version' => 1, 'effective_date' => Date.current.to_s }, data['sources'].first)
    refute_includes text, 'GRK_SBLGNT'
  end

  test 'always the live data: a new version and a retirement show up immediately' do
    call_tool(corpus: 'Hebrew OT')
    @row.publish_version!(effective_date: Date.current, status: 'active')
    assert_equal 2, JSON.parse(call_tool(corpus: 'Hebrew OT').last)['sources'].first['version']
    CorpusSource.active_for_corpus('Hebrew OT').first.retire!
    assert_equal 0, JSON.parse(call_tool(corpus: 'Hebrew OT').last)['count']
  end

  test 'rejects an unknown corpus and enforces the governance scope' do
    response, text = call_tool(corpus: 'Bible')
    assert response.error?
    assert_match(/Unknown corpus/, text)

    other = GrokBotConnection.create!(name: 'Other', scopes: %w[scripture])
    response, text = call_tool(other, corpus: 'Hebrew OT')
    assert response.error?
    assert_match(/not allowed/, text)
  end

  test 'the call is logged and cannot write' do
    assert_difference -> { GrokBotToolCall.where(tool_name: 'get_corpus_sources').count }, 1 do
      call_tool(corpus: 'Quran')
    end
    assert LsvMcp::Tools::GetCorpusSources.annotations_value.read_only_hint
    assert_raises(ActiveRecord::StatementInvalid) do
      LsvMcp::Tools::GetCorpusSources.send(:read_only) { CorpusSource.where(id: @row.id).update_all(status: 'retired') }
    end
    assert_equal 'active', @row.reload.status
  end
end
