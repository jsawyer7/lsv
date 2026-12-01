require 'test_helper'

class RulesToolsTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @connection = GrokBotConnection.create!(name: 'Bot', scopes: %w[governance])
    @heb = Rule.publish_new!(corpus_scope: 'Hebrew OT', rule_text: 'Hebrew rule.', effective_date: Date.current, status: 'active')
    Rule.publish_new!(corpus_scope: 'Quran', rule_text: 'Quran rule.', effective_date: Date.current, status: 'active')
  end

  def call(tool, connection: @connection, **args)
    response = tool.call(server_context: { connection: connection, remote_ip: '127.0.0.1' }, **args)
    [response, response.content.first[:text]]
  end

  test 'get_rule returns the active version only, exactly as stored' do
    response, text = call(LsvMcp::Tools::GetRule, rule_id: 'R-HEB-001')
    refute response.error?
    assert_equal({ 'rule_id' => 'R-HEB-001', 'corpus_scope' => 'Hebrew OT', 'version' => 1,
                   'effective_date' => Date.current.to_s, 'rule_text' => 'Hebrew rule.' }, JSON.parse(text)['rule'])
    @heb.publish_version!(rule_text: 'Hebrew rule v2.', effective_date: Date.current, status: 'active')
    assert_equal [2, 'Hebrew rule v2.'], JSON.parse(call(LsvMcp::Tools::GetRule, rule_id: 'r-heb-001').last)['rule'].values_at('version', 'rule_text')
  end

  test 'get_rule does not serve retired, draft or unknown rules' do
    Rule.active_for('R-HEB-001').retire!
    assert call(LsvMcp::Tools::GetRule, rule_id: 'R-HEB-001').first.error?
    d = Rule.publish_new!(corpus_scope: 'Hebrew OT', rule_text: 'draft', effective_date: Date.current, status: 'draft')
    assert call(LsvMcp::Tools::GetRule, rule_id: d.rule_id).first.error?
    assert call(LsvMcp::Tools::GetRule, rule_id: 'R-HEB-404').first.error?
  end

  test 'list_rules returns only the requested corpus, never another' do
    data = JSON.parse(call(LsvMcp::Tools::ListRules, corpus: 'Quran').last)
    assert_equal ['R-QUR-001'], data['rules'].map { |r| r['rule_id'] }
    refute_includes data.to_s, 'Hebrew rule'
    assert_equal 0, JSON.parse(call(LsvMcp::Tools::ListRules, corpus: 'Greek NT').last)['count']
    response, text = call(LsvMcp::Tools::ListRules, corpus: 'Bible')
    assert response.error?
    assert_match(/Unknown corpus/, text)
  end

  test 'both tools need the governance scope, are read-only and are logged' do
    other = GrokBotConnection.create!(name: 'Other', scopes: %w[scripture])
    assert call(LsvMcp::Tools::GetRule, connection: other, rule_id: 'R-HEB-001').first.error?
    assert call(LsvMcp::Tools::ListRules, connection: other, corpus: 'Quran').first.error?
    [LsvMcp::Tools::GetRule, LsvMcp::Tools::ListRules].each do |t|
      assert t.annotations_value.read_only_hint
      assert_raises(ActiveRecord::StatementInvalid) do
        t.send(:read_only) { Rule.where(id: @heb.id).update_all(rule_text: 'hacked') }
      end
    end
    assert_equal 'Hebrew rule.', @heb.reload.rule_text
    assert_difference -> { GrokBotToolCall.where(tool_name: 'list_rules').count }, 1 do
      call(LsvMcp::Tools::ListRules, corpus: 'Quran')
    end
  end
end
