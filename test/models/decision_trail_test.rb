require 'test_helper'

class DecisionTrailTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @run = make_run(status: 'in_progress', current_round: 2)
    @rule = Rule.publish_new!(corpus_scope: 'Hebrew OT', rule_text: 'Be literal.', effective_date: Date.current, status: 'active')
    @wr = WorkflowRule.publish_new!(category: 'routing', applies_to: 'all', corpus_scope: 'all', rule_text: 'Route.', effective_date: Date.current, status: 'active')
  end

  def add(**attrs)
    DecisionTrail.create!({ translation_run: @run, bot_name: 'Translator', round_number: 1, output_type: 'draft', output_text: 'A draft.' }.merge(attrs))
  end

  def blocked(&block)
    assert_raises(ActiveRecord::StatementInvalid, ActiveRecord::ReadOnlyRecord) { ActiveRecord::Base.transaction(requires_new: true, &block) }
  end

  test 'schema matches the spec' do
    cols = DecisionTrail.columns_hash
    assert_equal %w[bot_name client_request_id confidence created_at decision_id id output_text output_type recorded_by round_number rule_ids_cited translation_run_id], cols.keys.sort
    assert_equal [:integer, :text], cols.values_at('round_number', 'output_text').map(&:type)
    assert cols['rule_ids_cited'].array
    cols.except('confidence', 'client_request_id', 'recorded_by').each_value { |c| refute c.null }
    assert cols['confidence'].null
    assert cols['client_request_id'].null
    assert cols['recorded_by'].null, 'rows written before recorded_by existed have none'
    refute_includes cols.keys, 'updated_at'
    assert DecisionTrail.connection.foreign_keys(:decision_trails).any? { |fk| fk.to_table == 'translation_runs' && fk.column == 'translation_run_id' }
    assert DecisionTrail.connection.indexes(:decision_trails).any? { |i| i.columns == %w[decision_id] && i.unique }
  end

  test 'bots, output types and confidences are exactly the spec lists' do
    assert_equal ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge'], DecisionTrail::BOTS
    assert_equal %w[word_file context_note draft review ruling escalation], DecisionTrail::OUTPUT_TYPES
    assert_equal %w[high medium low], DecisionTrail::CONFIDENCES
    DecisionTrail::BOTS.each { |b| assert add(bot_name: b).persisted? }
    DecisionTrail::OUTPUT_TYPES.each { |t| assert add(output_type: t).persisted? }
    DecisionTrail::CONFIDENCES.each { |c| assert add(confidence: c).confidence == c }
    assert_nil add.confidence
    [{ bot_name: 'Manager' }, { output_type: 'poem' }, { confidence: 'certain' }, { round_number: 0 }, { output_text: ' ' }].each do |bad|
      refute DecisionTrail.new({ translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x' }.merge(bad)).valid?, bad.to_s
    end
  end

  test 'decision ids are DT-001 style, sequential and unique' do
    ActiveRecord::Base.connection.reset_pk_sequence!('decision_trails')
    ids = 3.times.map { add.decision_id }
    assert_equal %w[DT-001 DT-002 DT-003], ids
    refute DecisionTrail.new(decision_id: 'DT-1', translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x').valid?
  end

  test 'many rows per run, ordered by round then bot in workflow order' do
    add(round_number: 2, bot_name: 'Judge', output_type: 'ruling')
    add(round_number: 1, bot_name: 'Judge', output_type: 'ruling')
    add(round_number: 1, bot_name: 'Lexicon', output_type: 'word_file')
    add(round_number: 2, bot_name: 'Translator')
    add(round_number: 1, bot_name: 'Rules Checker', output_type: 'review')
    add(round_number: 1, bot_name: 'Book Owner', output_type: 'context_note')
    add(round_number: 1, bot_name: 'Translator')
    other = make_run(text_content: make_verse(verse: '2'))
    add(translation_run: other)
    assert_equal 7, @run.decision_trails.count
    assert_equal [[1, 'Lexicon'], [1, 'Book Owner'], [1, 'Translator'], [1, 'Rules Checker'], [1, 'Judge'], [2, 'Translator'], [2, 'Judge']],
                 @run.decision_trails.in_order.pluck(:round_number, :bot_name)
  end

  test 'cited rules are stored as a list; they must exist and be well formed' do
    row = add(rule_ids_cited: [@rule.rule_id, @wr.rule_id, ' r-heb-001 '])
    assert_equal %w[R-HEB-001 WR-001], row.reload.rule_ids_cited
    assert_equal [], add.rule_ids_cited
    refute DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x', rule_ids_cited: ['R-HEB-999']).valid?
    refute DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x', rule_ids_cited: ['nonsense']).valid?
    @rule.publish_version!(rule_text: 'v2', effective_date: Date.current, status: 'active')
    assert add(rule_ids_cited: ['R-HEB-001']).persisted?
  end

  test 'APPEND-ONLY: saved rows cannot be updated or destroyed through ActiveRecord' do
    row = add
    assert_raises(ActiveRecord::ReadOnlyRecord) { row.update(output_text: 'changed') }
    assert_raises(ActiveRecord::ReadOnlyRecord) { row.update!(decision_id: 'DT-999') }
    refute row.destroy
    assert_raises(ActiveRecord::RecordNotDestroyed) { row.destroy! }
    blocked { row.update_column(:output_text, 'x') }
    blocked { row.update_columns(output_text: 'x') }
    blocked { row.delete }
    assert_equal 'A draft.', DecisionTrail.find(row.id).output_text
    assert DecisionTrail.exists?(row.id)
  end

  test 'APPEND-ONLY: the database itself rejects UPDATE, DELETE and TRUNCATE, however issued' do
    row = add
    assert AppendOnlyTable.installed?('decision_trails')
    blocked { DecisionTrail.where(id: row.id).update_all(output_text: 'hacked') }
    blocked { DecisionTrail.where(id: row.id).update_all(decision_id: 'DT-999') }
    blocked { DecisionTrail.where(id: row.id).update_all(bot_name: 'Judge') }
    blocked { DecisionTrail.where(id: row.id).delete_all }
    blocked { DecisionTrail.delete_all }
    blocked { DecisionTrail.connection.execute("UPDATE decision_trails SET output_text = 'x'") }
    blocked { DecisionTrail.connection.execute('DELETE FROM decision_trails') }
    blocked { DecisionTrail.connection.execute('TRUNCATE decision_trails') }
    blocked { DecisionTrail.connection.execute('TRUNCATE decision_trails CASCADE') }
    blocked { DecisionTrail.connection.execute("UPDATE decision_trails SET output_text = 'x' WHERE id = #{row.id}") }
    blocked { TranslationRun.where(id: @run.id).delete_all }
    assert_equal ['A draft.', 'DT-' + format('%03d', row.id)], [DecisionTrail.find(row.id).output_text, DecisionTrail.find(row.id).decision_id]
  end

  test 'database constraints hold even if validations are bypassed' do
    attrs = { translation_run_id: @run.id, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x' }
    n = DecisionTrail.maximum(:id).to_i
    { bot_name: 'Manager', output_type: 'poem', confidence: 'certain', round_number: 0, output_text: ' ', decision_id: 'bad' }.each_with_index do |(k, v), i|
      row = DecisionTrail.new(attrs.merge(decision_id: "DT-9#{i}0").merge(k => v))
      assert_raises(ActiveRecord::StatementInvalid, k.to_s) { row.save!(validate: false) }
    end
    assert_raises(ActiveRecord::InvalidForeignKey) { DecisionTrail.new(attrs.merge(translation_run_id: 0, decision_id: 'DT-990')).save!(validate: false) }
    assert_equal n, DecisionTrail.maximum(:id).to_i
  end

  test 'output is stored exactly, including unicode and length up to the cap' do
    text = "βίβλος γενέσεως — בְּרֵאשִׁית\n" * 100
    assert_equal text, add(output_text: text).reload.output_text
    assert add(output_text: 'a' * DecisionTrail::MAX_OUTPUT_CHARS).persisted?
    refute DecisionTrail.new(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'a' * (DecisionTrail::MAX_OUTPUT_CHARS + 1)).valid?
  end
end
