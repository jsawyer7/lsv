require 'test_helper'

class RuleTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  def make(**attrs)
    Rule.publish_new!({ corpus_scope: 'Hebrew OT', rule_text: 'Translate literally.', effective_date: Date.current, status: 'active' }.merge(attrs))
  end

  test 'schema matches the spec: columns, unique rule_id+version, active+corpus_scope index' do
    cols = Rule.columns_hash
    assert_equal %w[active corpus_scope created_at effective_date id rule_id rule_text status updated_at updated_by_id version], cols.keys.sort
    assert_equal [:boolean, :integer, :date, :text], cols.values_at('active', 'version', 'effective_date', 'rule_text').map(&:type)
    cols.slice(*%w[rule_id rule_text corpus_scope version active effective_date status]).each_value { |c| refute c.null }
    indexes = Rule.connection.indexes(:rules)
    assert indexes.any? { |i| i.columns == %w[rule_id version] && i.unique && i.where.nil? }, 'unique rule_id+version'
    assert indexes.any? { |i| i.columns == %w[active corpus_scope] && !i.unique }, 'index active+corpus_scope'
  end

  test 'ids are stable, per-corpus sequential, and carry the corpus code' do
    ids = [make, make, make(corpus_scope: 'Greek OT/LXX'), make(corpus_scope: 'Greek NT'), make(corpus_scope: 'Quran')].map(&:rule_id)
    assert_equal %w[R-HEB-001 R-HEB-002 R-LXX-001 R-GNT-001 R-QUR-001], ids
  end

  test 'a manual id like R-HEB-014 is accepted when it matches the corpus' do
    assert_equal 'R-HEB-014', make(rule_id: 'r-heb-014').rule_id
    assert_equal 'R-HEB-015', make.rule_id
  end

  test 'rules can never be mixed across corpora' do
    r = Rule.new(rule_id: 'R-HEB-014', corpus_scope: 'Quran', rule_text: 'x', effective_date: Date.current, status: 'draft', version: 1)
    refute r.valid?
    assert_match(/never mixed across corpora/, r.errors.full_messages.to_sentence)
    assert_raises(ActiveRecord::StatementInvalid) { r.save!(validate: false) }
    refute Rule.new(rule_id: 'HEB-014', corpus_scope: 'Hebrew OT', rule_text: 'x', effective_date: Date.current, status: 'draft', version: 1).valid?
    refute Rule.new(rule_id: 'R-XXX-014', corpus_scope: 'Hebrew OT', rule_text: 'x', effective_date: Date.current, status: 'draft', version: 1).valid?
  end

  test 'update inserts the next version, previous goes inactive, history kept, nothing deleted' do
    v1 = make
    v2 = v1.publish_version!(rule_text: 'Translate more literally.', effective_date: Date.current, status: 'active')
    assert_equal [1, 2], Rule.where(rule_id: 'R-HEB-001').order(:version).pluck(:version)
    assert_equal ['R-HEB-001', 'Hebrew OT', true], [v2.rule_id, v2.corpus_scope, v2.active]
    refute v1.reload.active?
    assert_equal 'Translate literally.', v1.rule_text
    assert_equal 1, Rule.where(rule_id: 'R-HEB-001', active: true).count
    v3 = v2.publish_version!(rule_text: 'v3', effective_date: Date.current, status: 'active')
    assert_equal 3, v3.version
    assert_equal 3, Rule.count
  end

  test 'bots query SELECT * FROM rules WHERE rule_id = ? AND active = true' do
    sql = Rule.where(rule_id: 'R-HEB-001', active: true).to_sql
    assert_match(/FROM "rules" WHERE "rules"."rule_id" = 'R-HEB-001' AND "rules"."active" = TRUE/, sql)
    v1 = make
    assert_equal v1, Rule.active_for('R-HEB-001')
    v1.publish_version!(rule_text: 'new', effective_date: Date.current, status: 'active')
    assert_equal 'new', Rule.active_for('R-HEB-001').rule_text
    assert_nil Rule.active_for('R-HEB-999')
  end

  test 'listing by corpus returns only that corpus and only active rules' do
    make
    make
    make(corpus_scope: 'Quran')
    make(status: 'draft')
    make.retire!
    assert_equal %w[R-HEB-001 R-HEB-002], Rule.active_for_corpus('Hebrew OT').order(:rule_id).pluck(:rule_id)
    assert_equal %w[R-QUR-001], Rule.active_for_corpus('Quran').pluck(:rule_id)
    assert_empty Rule.active_for_corpus('Greek NT')
  end

  test 'draft versions never replace the active one' do
    v1 = make
    d = v1.publish_version!(rule_text: 'draft', effective_date: Date.current, status: 'draft')
    refute d.active?
    assert_equal v1, Rule.active_for('R-HEB-001')
  end

  test 'saved rows cannot be edited in place or deleted' do
    r = make
    { rule_text: 'x', corpus_scope: 'Quran', effective_date: Date.current + 5, version: 4, rule_id: 'R-HEB-099' }.each do |attr, value|
      refute r.reload.update(attr => value), "#{attr} must be immutable"
    end
    refute r.destroy
    assert_raises(ActiveRecord::RecordNotDestroyed) { r.destroy! }
    assert Rule.exists?(r.id)
  end

  test 'corpus of a rule cannot change across versions' do
    r = make
    bad = Rule.new(rule_id: r.rule_id, corpus_scope: 'Quran', rule_text: 'x', effective_date: Date.current, status: 'draft', version: 2)
    refute bad.valid?
  end

  test 'database enforces the invariants even without validations' do
    attrs = make.attributes.except('id')
    assert_raises(ActiveRecord::RecordNotUnique) { Rule.new(attrs.merge('version' => 2)).save!(validate: false) }
    assert_raises(ActiveRecord::RecordNotUnique) { Rule.new(attrs.merge('active' => false, 'status' => 'draft')).save!(validate: false) }
    assert_raises(ActiveRecord::StatementInvalid) { Rule.new(attrs.merge('rule_id' => 'R-HEB-020', 'status' => 'bogus', 'active' => false)).save!(validate: false) }
    assert_raises(ActiveRecord::StatementInvalid) { Rule.new(attrs.merge('rule_id' => 'R-HEB-021', 'status' => 'active', 'active' => false)).save!(validate: false) }
    assert_raises(ActiveRecord::StatementInvalid) { Rule.new(attrs.merge('rule_id' => 'R-HEB-022', 'version' => 0, 'status' => 'draft', 'active' => false)).save!(validate: false) }
    assert_raises(ActiveRecord::StatementInvalid) { Rule.new(attrs.merge('rule_id' => 'R-HEB-023', 'corpus_scope' => 'Bible')).save!(validate: false) }
  end

  test 'rule text and date are required' do
    refute Rule.new(corpus_scope: 'Hebrew OT', rule_text: '', effective_date: Date.current, status: 'active').valid?
    refute Rule.new(corpus_scope: 'Hebrew OT', rule_text: 'x', effective_date: nil, status: 'active').valid?
  end
end
