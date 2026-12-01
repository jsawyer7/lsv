require 'test_helper'

class WorkflowRulesToolsTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @connection = GrokBotConnection.create!(name: 'Bot', scopes: %w[governance])
    @judge = mk('judge_behavior', 'Judge', 'all', 'Judge rule.')
    mk('routing', 'all', 'all', 'Everyone routes.')
    mk('routing', 'Manager', 'Quran', 'Manager Quran routing.')
    mk('escalation', 'Judge', 'Hebrew OT', 'Judge Hebrew escalation.')
  end

  def mk(category, applies_to, corpus, text)
    WorkflowRule.publish_new!(category: category, applies_to: applies_to, corpus_scope: corpus, rule_text: text,
                              effective_date: Date.current, status: 'active')
  end

  def call(tool, connection: @connection, **args)
    r = tool.call(server_context: { connection: connection, remote_ip: '127.0.0.1' }, **args)
    [r, r.content.first[:text]]
  end

  def list(**args)
    JSON.parse(call(LsvMcp::Tools::ListWorkflowRules, **args).last)
  end

  test 'get_workflow_rule returns the active version only' do
    data = JSON.parse(call(LsvMcp::Tools::GetWorkflowRule, rule_id: 'wr-001').last)['workflow_rule']
    assert_equal({ 'rule_id' => 'WR-001', 'category' => 'judge_behavior', 'applies_to' => 'Judge', 'corpus_scope' => 'all',
                   'version' => 1, 'effective_date' => Date.current.to_s, 'rule_text' => 'Judge rule.' }, data)
    @judge.publish_version!(rule_text: 'Judge rule v2.', effective_date: Date.current, status: 'active')
    assert_equal [2, 'Judge rule v2.'], JSON.parse(call(LsvMcp::Tools::GetWorkflowRule, rule_id: 'WR-001').last)['workflow_rule'].values_at('version', 'rule_text')
    WorkflowRule.active_for('WR-001').retire!
    assert call(LsvMcp::Tools::GetWorkflowRule, rule_id: 'WR-001').first.error?
    assert call(LsvMcp::Tools::GetWorkflowRule, rule_id: 'WR-404').first.error?
  end

  test 'list returns rules for the bot plus all, nothing for other bots' do
    assert_equal ['WR-001', 'WR-002', 'WR-004'], list(applies_to: 'Judge')['workflow_rules'].map { |r| r['rule_id'] }
    assert_equal ['WR-002', 'WR-003'], list(applies_to: 'Manager')['workflow_rules'].map { |r| r['rule_id'] }
    assert_equal ['WR-002'], list(applies_to: 'Nobody')['workflow_rules'].map { |r| r['rule_id'] }
  end

  test 'category and corpus filters; corpus returns that corpus plus all, never another corpus' do
    assert_equal ['WR-004'], list(applies_to: 'Judge', category: 'escalation')['workflow_rules'].map { |r| r['rule_id'] }
    hebrew = list(applies_to: 'Judge', corpus: 'Hebrew OT')['workflow_rules'].map { |r| r['rule_id'] }
    assert_equal ['WR-001', 'WR-002', 'WR-004'], hebrew
    quran = list(applies_to: 'Judge', corpus: 'Quran')
    assert_equal ['WR-001', 'WR-002'], quran['workflow_rules'].map { |r| r['rule_id'] }
    refute_includes quran.to_s, 'Hebrew escalation'
    assert_equal ['WR-003'], list(applies_to: 'Manager', corpus: 'Quran', category: 'routing')['workflow_rules'].map { |r| r['rule_id'] }.reject { |i| i == 'WR-002' }
  end

  test 'inactive rules are never listed and changes show up immediately' do
    list(applies_to: 'Judge')
    WorkflowRule.publish_new!(category: 'routing', applies_to: 'Judge', corpus_scope: 'all', rule_text: 'd', effective_date: Date.current, status: 'draft')
    WorkflowRule.active_for('WR-004').retire!
    @judge.publish_version!(rule_text: 'changed', effective_date: Date.current, status: 'active')
    data = list(applies_to: 'Judge')['workflow_rules']
    assert_equal ['WR-001', 'WR-002'], data.map { |r| r['rule_id'] }
    assert_equal 'changed', data.first['rule_text']
  end

  test 'bad input is rejected' do
    assert call(LsvMcp::Tools::ListWorkflowRules, applies_to: ' ').first.error?
    assert call(LsvMcp::Tools::ListWorkflowRules, applies_to: 'Judge', category: 'nope').first.error?
    assert call(LsvMcp::Tools::ListWorkflowRules, applies_to: 'Judge', corpus: 'all').first.error?
  end

  test 'scope required, read-only, no writes, logged' do
    other = GrokBotConnection.create!(name: 'Other', scopes: %w[scripture])
    assert call(LsvMcp::Tools::GetWorkflowRule, connection: other, rule_id: 'WR-001').first.error?
    assert call(LsvMcp::Tools::ListWorkflowRules, connection: other, applies_to: 'Judge').first.error?
    [LsvMcp::Tools::GetWorkflowRule, LsvMcp::Tools::ListWorkflowRules].each do |t|
      assert t.annotations_value.read_only_hint
      assert_raises(ActiveRecord::StatementInvalid) { t.send(:read_only) { WorkflowRule.where(id: @judge.id).update_all(rule_text: 'hacked') } }
    end
    assert_equal 'Judge rule.', @judge.reload.rule_text
    assert_difference -> { GrokBotToolCall.where(tool_name: 'list_workflow_rules').count }, 1 do
      call(LsvMcp::Tools::ListWorkflowRules, applies_to: 'Judge')
    end
  end
end
