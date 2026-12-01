require 'test_helper'

class WorkflowRuleTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  def make(**attrs)
    WorkflowRule.publish_new!({ category: 'routing', applies_to: 'Judge', corpus_scope: 'all', rule_text: 'Route X to Y.',
                                effective_date: Date.current, status: 'active' }.merge(attrs))
  end

  test 'schema matches the spec' do
    cols = WorkflowRule.columns_hash
    assert_equal %w[active applies_to category corpus_scope created_at effective_date id rule_id rule_text status updated_at updated_by_id version], cols.keys.sort
    assert_equal [:boolean, :integer, :date, :text], cols.values_at('active', 'version', 'effective_date', 'rule_text').map(&:type)
    cols.slice(*%w[rule_id rule_text category applies_to corpus_scope version active effective_date status]).each_value { |c| refute c.null }
    idx = WorkflowRule.connection.indexes(:workflow_rules)
    assert idx.any? { |i| i.columns == %w[rule_id version] && i.unique && i.where.nil? }, 'unique rule_id+version'
    assert idx.any? { |i| i.columns == %w[active category corpus_scope] && !i.unique }, 'index active, category, corpus_scope'
  end

  test 'categories are exactly the five in the spec' do
    assert_equal %w[routing communication_limit judge_behavior escalation manager_behavior], WorkflowRule::CATEGORIES
    WorkflowRule::CATEGORIES.each { |c| assert make(category: c).persisted? }
    refute WorkflowRule.new(category: 'other', applies_to: 'x', corpus_scope: 'all', rule_text: 'x', effective_date: Date.current, status: 'draft').valid?
  end

  test 'corpus scope is one of the four corpora or all' do
    (WorkflowRule::CORPORA + ['all']).each { |c| assert make(corpus_scope: c).persisted? }
    refute WorkflowRule.new(category: 'routing', applies_to: 'x', corpus_scope: 'Bible', rule_text: 'x', effective_date: Date.current, status: 'draft').valid?
    refute WorkflowRule.new(category: 'routing', applies_to: 'x', corpus_scope: 'All', rule_text: 'x', effective_date: Date.current, status: 'draft').valid?
  end

  test 'ids are WR-001 style, stable, sequential; manual ids accepted' do
    assert_equal %w[WR-001 WR-002], [make.rule_id, make.rule_id]
    assert_equal 'WR-010', make(rule_id: 'wr-010').rule_id
    assert_equal 'WR-011', make.rule_id
    %w[WR-1 R-001 WR001 WR-001a].each do |bad|
      refute WorkflowRule.new(rule_id: bad, category: 'routing', applies_to: 'x', corpus_scope: 'all', rule_text: 'x', effective_date: Date.current, status: 'draft', version: 1).valid?, bad
    end
  end

  test 'update inserts the next version, previous goes inactive, history kept' do
    v1 = make
    v2 = v1.publish_version!(rule_text: 'v2', applies_to: 'Manager', effective_date: Date.current, status: 'active')
    assert_equal [1, 2], WorkflowRule.where(rule_id: 'WR-001').order(:version).pluck(:version)
    assert_equal ['WR-001', 'routing', 'all', 'Manager', true], [v2.rule_id, v2.category, v2.corpus_scope, v2.applies_to, v2.active]
    refute v1.reload.active?
    assert_equal ['Judge', 'Route X to Y.'], [v1.applies_to, v1.rule_text]
    assert_equal 1, WorkflowRule.where(rule_id: 'WR-001', active: true).count
    assert_equal 3, v2.publish_version!(rule_text: 'v3', effective_date: Date.current, status: 'active').version
    assert_equal 3, WorkflowRule.count
  end

  test 'bots query WHERE active = true AND (applies_to = ? OR applies_to = all)' do
    sql = WorkflowRule.active_for_bot('Judge').to_sql
    assert_match(/"active" = TRUE AND \(applies_to = 'Judge' OR applies_to = 'all'\)/, sql)
    make(applies_to: 'Judge', rule_text: 'judge only')
    make(applies_to: 'all', rule_text: 'for everyone')
    make(applies_to: 'Manager', rule_text: 'manager only')
    make(applies_to: 'Judge', status: 'draft')
    make(applies_to: 'Judge').retire!
    assert_equal ['for everyone', 'judge only'], WorkflowRule.active_for_bot('Judge').pluck(:rule_text).sort
    assert_equal ['for everyone', 'manager only'], WorkflowRule.active_for_bot('Manager').pluck(:rule_text).sort
    assert_equal ['for everyone'], WorkflowRule.active_for_bot('Unknown').pluck(:rule_text)
  end

  test 'all is normalised and bot names are trimmed' do
    assert_equal 'all', make(applies_to: ' ALL ').applies_to
    assert_equal 'Judge', make(applies_to: '  Judge ').applies_to
    refute WorkflowRule.new(category: 'routing', applies_to: '  ', corpus_scope: 'all', rule_text: 'x', effective_date: Date.current, status: 'draft').valid?
  end

  test 'draft versions never replace the active one' do
    v1 = make
    refute v1.publish_version!(rule_text: 'd', effective_date: Date.current, status: 'draft').active?
    assert_equal v1, WorkflowRule.active_for('WR-001')
  end

  test 'saved rows are immutable and cannot be deleted' do
    r = make
    { rule_text: 'x', category: 'escalation', applies_to: 'Manager', corpus_scope: 'Quran', effective_date: Date.current + 4, version: 3, rule_id: 'WR-099' }.each do |a, v|
      refute r.reload.update(a => v), "#{a} must be immutable"
    end
    refute r.destroy
    assert_raises(ActiveRecord::RecordNotDestroyed) { r.destroy! }
    assert WorkflowRule.exists?(r.id)
  end

  test 'category and corpus of a rule cannot change across versions' do
    r = make
    attrs = { rule_id: r.rule_id, applies_to: 'x', rule_text: 'x', effective_date: Date.current, status: 'draft', version: 2 }
    refute WorkflowRule.new(attrs.merge(category: 'escalation', corpus_scope: 'all')).valid?
    refute WorkflowRule.new(attrs.merge(category: 'routing', corpus_scope: 'Quran')).valid?
  end

  test 'database enforces the invariants without validations' do
    a = make.attributes.except('id')
    assert_raises(ActiveRecord::RecordNotUnique) { WorkflowRule.new(a.merge('version' => 2)).save!(validate: false) }
    assert_raises(ActiveRecord::RecordNotUnique) { WorkflowRule.new(a.merge('active' => false, 'status' => 'draft')).save!(validate: false) }
    { 'category' => 'x', 'corpus_scope' => 'Bible', 'status' => 'bogus', 'applies_to' => ' ', 'version' => 0, 'rule_id' => 'WR-X' }.each_with_index do |(k, v), i|
      extra = k == 'status' ? { 'active' => false } : {}
      extra['rule_id'] = "WR-9#{i}0" unless k == 'rule_id'
      assert_raises(ActiveRecord::StatementInvalid, k) { WorkflowRule.new(a.merge(extra).merge(k => v)).save!(validate: false) }
    end
    assert_raises(ActiveRecord::StatementInvalid) { WorkflowRule.new(a.merge('rule_id' => 'WR-950', 'status' => 'active', 'active' => false)).save!(validate: false) }
  end
end
