require 'test_helper'

class TranslationRunTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup { ActiveRecord::Base.connection.reset_pk_sequence!('translation_runs') }

  test 'schema matches the spec' do
    cols = TranslationRun.columns_hash
    assert_equal %w[assigned_bots completed_at corpus created_at created_by_id current_round id notes parent_run_id run_type source_id
                    started_at status text_content_id token_counts translation_run_id updated_at], cols.keys.sort
    assert_equal :uuid, cols['text_content_id'].type
    assert_equal :jsonb, cols['token_counts'].type
    assert_equal :integer, cols['current_round'].type
    assert cols['assigned_bots'].array
    %w[translation_run_id run_type corpus text_content_id source_id status current_round assigned_bots token_counts].each { |c| refute cols[c].null, c }
    %w[parent_run_id started_at completed_at created_by_id notes].each { |c| assert cols[c].null, c }
    fks = TranslationRun.connection.foreign_keys(:translation_runs).map { |fk| [fk.column, fk.to_table] }
    assert_includes fks, %w[parent_run_id translation_runs]
    assert_includes fks, %w[text_content_id text_contents]
    assert_includes fks, %w[source_id sources]
    assert_empty cols.keys.grep(/verse|content_text|lsv_literal/), 'no verse text lives in Operations'
    assert TranslationRun.connection.indexes(:translation_runs).any? { |i| i.columns == %w[translation_run_id] && i.unique }
  end

  test 'ids are TR-001 style, sequential, defaults are queued / original / round 1' do
    a = make_run
    b = make_run
    assert_equal %w[TR-001 TR-002], [a.translation_run_id, b.translation_run_id]
    assert_equal ['queued', 'original', 1, [], {}, nil, nil, nil], [a.status, a.run_type, a.current_round, a.assigned_bots, a.token_counts, a.parent_run_id, a.started_at, a.completed_at]
    refute TranslationRun.new(translation_run_id: 'TR-1', corpus: 'Hebrew OT', source: a.source, text_content: a.text_content).valid?
  end

  test 'statuses, run types and corpora are exactly the spec lists' do
    assert_equal %w[queued in_progress rules_review judge_review escalated approved rejected], TranslationRun::STATUSES
    assert_equal %w[original challenge], TranslationRun::RUN_TYPES
    assert_equal ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran'], TranslationRun::CORPORA
    assert_equal 2, TranslationRun::MAX_ROUNDS
    TranslationRun::STATUSES.each { |s| assert make_run(status: s).persisted?, s }
    refute make_run.dup.tap { |r| r.status = 'open' }.valid?
  end

  test 'translation_run_id and the run identity can never change' do
    run = make_run
    other_verse = make_verse(verse: '2')
    { translation_run_id: 'TR-099', run_type: 'challenge', corpus: 'Quran', text_content_id: other_verse.id, source_id: run.source_id + 1, parent_run_id: run.id }.each do |attr, value|
      refute run.reload.update(attr => value), "#{attr} must be immutable"
    end
    assert_db_rejects { run.update_column(:translation_run_id, 'X-1') }
    assert run.reload.update(status: 'in_progress', notes: 'ok')
  end

  test 'challenge needs a parent that is the same verse and corpus; originals must not have one' do
    original = make_run
    challenge = make_run(run_type: 'challenge', parent_run: original)
    assert_equal original, challenge.parent_run
    assert_equal [challenge], original.challenges.to_a
    assert_equal [original.corpus, original.text_content_id, original.source_id], [challenge.corpus, challenge.text_content_id, challenge.source_id]

    refute TranslationRun.new(run_type: 'challenge', corpus: 'Hebrew OT', source: original.source, text_content: original.text_content).valid?
    refute TranslationRun.new(run_type: 'original', parent_run: original, corpus: 'Hebrew OT', source: original.source, text_content: original.text_content).valid?
    other_verse = make_verse(verse: '2')
    bad = TranslationRun.new(run_type: 'challenge', parent_run: original, corpus: 'Hebrew OT', source: original.source, text_content: other_verse)
    refute bad.valid?
    assert_match(/same verse/, bad.errors.full_messages.to_sentence)
    bad = TranslationRun.new(run_type: 'challenge', parent_run: original, corpus: 'Quran', source: original.source, text_content: original.text_content)
    refute bad.valid?
    assert_match(/corpora are never mixed/, bad.errors.full_messages.to_sentence)
    # challenges of challenges are fine: each points at the run it disputes
    assert make_run(run_type: 'challenge', parent_run: challenge).persisted?
  end

  test 'database enforces parent/type consistency and no self-parent' do
    run = make_run
    assert_db_rejects { run.update_columns(run_type: 'challenge') }
    assert_db_rejects { run.update_columns(parent_run_id: run.id) }
    assert_db_rejects { run.update_columns(parent_run_id: make_run.id) }
    assert_db_rejects { run.update_columns(current_round: 3) }
    assert_db_rejects { run.update_columns(current_round: 0) }
    assert_db_rejects { run.update_columns(status: 'open') }
    assert_db_rejects { run.update_columns(corpus: 'Bible') }
    assert_db_rejects { run.update_columns(token_counts: [1].to_json) }
    assert_db_rejects { run.update_columns(assigned_bots: ['Nobody']) }
  end

  test 'the verse must belong to the source, and the source must be bound to the corpus' do
    other_lang = Language.unscoped.create!(code: 'grc', name: 'Greek')
    sbl = Source.unscoped.create!(code: 'GRK_SBLGNT', name: 'SBL', language: other_lang)
    verse = make_verse
    refute TranslationRun.new(corpus: 'Hebrew OT', source: sbl, text_content: verse).valid?

    sbl_verse = make_verse(verse: '9', source: sbl)
    unbound = TranslationRun.new(corpus: 'Greek NT', source: sbl, text_content: sbl_verse)
    refute unbound.valid?
    assert_match(/not an active Corpus Sources binding/, unbound.errors.full_messages.to_sentence)
    # mixing corpora: a Hebrew source is not allowed for the Quran
    mixed = TranslationRun.new(corpus: 'Quran', source: verse.source, text_content: verse)
    refute mixed.valid?
    CorpusSource.publish_new!(corpus: 'Greek NT', source: sbl, effective_date: Date.current, status: 'active')
    assert TranslationRun.create!(corpus: 'Greek NT', source: sbl, text_content: sbl_verse).persisted?
    # retiring the binding stops NEW runs only; existing runs keep working
    run = TranslationRun.find_by!(source_id: sbl.id)
    CorpusSource.active_for_corpus('Greek NT').first.retire!
    assert run.reload.update(status: 'in_progress')
    refute TranslationRun.new(corpus: 'Greek NT', source: sbl, text_content: make_verse(verse: '10', source: sbl)).valid?
  end

  test 'assigned bots and token counts are validated' do
    run = make_run(assigned_bots: ['Lexicon', 'Manager'])
    refute run.update(assigned_bots: ['Wizard'])
    run.reload
    assert run.update(token_counts: { 'Judge' => { 'input_tokens' => 5, 'output_tokens' => 2, 'calls' => 1 } })
    [{ 'Wizard' => { 'input_tokens' => 1 } }, { 'Judge' => { 'input_tokens' => -1 } }, { 'Judge' => { 'x' => 1 } }, { 'Judge' => 5 }, { 'Judge' => { 'input_tokens' => 'a lot' } }].each do |bad|
      refute run.reload.update(token_counts: bad), bad.to_s
    end
    run.reload
    run.token_counts_json = '{not json'
    refute run.valid?
    run.token_counts_json = '{"Judge": {"input_tokens": 1, "output_tokens": 1, "calls": 1}}'
    assert run.valid?
  end

  test 'the app moves a run along the allowed table and stamps started_at and completed_at' do
    run = make_run
    assert_raises(TranslationRun::TransitionError) { run.advance!('approved') }
    assert_raises(TranslationRun::TransitionError) { run.advance!('queued') }
    assert_raises(TranslationRun::TransitionError) { run.advance!('open') }
    run.advance!('in_progress')
    assert run.started_at.present?
    started = run.started_at
    run.advance!('rules_review')
    run.advance!('judge_review')
    assert_equal 'judge_review', run.reload.status
    res = run.advance!('approved')
    assert_equal ['approved', 1, false], [res[:status], res[:current_round], res[:auto_escalated]]
    assert run.completed_at.present?
    assert_equal started, run.started_at
    %w[in_progress rules_review judge_review queued escalated rejected].each do |to|
      assert_raises(TranslationRun::TransitionError, to) { run.advance!(to) }
    end
  end

  test 'going back starts round 2; a third round escalates to Jeff automatically' do
    run = make_run
    run.advance!('in_progress')
    run.advance!('rules_review')
    res = run.advance!('in_progress')
    assert_equal ['in_progress', 2, false], [res[:status], res[:current_round], res[:auto_escalated]]
    run.advance!('rules_review')
    run.advance!('judge_review')
    res = run.advance!('in_progress')
    assert_equal ['escalated', 2, true], [res[:status], res[:current_round], res[:auto_escalated]]
    assert_nil run.completed_at
    assert_raises(TranslationRun::TransitionError) { run.advance!('in_progress') }
    # a run may also be escalated by hand from any working status
    other = make_run(text_content: make_verse(verse: '2'))
    other.advance!('escalated')
    assert_equal 'escalated', other.reload.status
  end

  test 'record_outcome! needs judge_review and the Judge ruling of the current round, and is final and idempotent' do
    run = make_run
    ruling = ->(round) { DecisionTrail.create!(translation_run: run, bot_name: 'Judge', round_number: round, output_type: 'ruling', output_text: 'r') }
    assert_raises(TranslationRun::TransitionError, 'a queued run has no outcome') { run.record_outcome!('approved') }
    run.update!(status: 'judge_review')
    err = assert_raises(TranslationRun::TransitionError) { run.record_outcome!('approved') }
    assert_match(/has not recorded a ruling/, err.message)
    assert_raises(TranslationRun::TransitionError) { run.record_outcome!('escalated') }
    assert_raises(TranslationRun::TransitionError) { run.record_outcome!('in_progress') }
    ruling.call(1)
    assert_equal({ status: 'approved', already_recorded: false }, run.record_outcome!('approved'))
    assert run.reload.completed_at.present?
    assert_equal({ status: 'approved', already_recorded: true }, run.record_outcome!('approved'))
    assert_raises(TranslationRun::TransitionError) { run.record_outcome!('rejected') }
    assert_equal 'approved', run.reload.status
  end

  test 'token counts are added per bot' do
    run = make_run
    run.add_tokens!('Judge', input_tokens: 100, output_tokens: 20)
    run.add_tokens!('Judge', input_tokens: 5, output_tokens: 1)
    run.add_tokens!('Translator', input_tokens: 7, output_tokens: nil)
    assert_equal({ 'Judge' => { 'input_tokens' => 105, 'output_tokens' => 21, 'calls' => 2 },
                   'Translator' => { 'input_tokens' => 7, 'output_tokens' => 0, 'calls' => 1 } }, run.reload.token_counts)
    assert_raises(TranslationRun::TransitionError) { run.add_tokens!('Wizard', input_tokens: 1, output_tokens: 1) }
  end

  test 'runs are never deleted, and a run with decisions or challenges cannot be removed at all' do
    run = make_run
    refute run.destroy
    assert_raises(ActiveRecord::RecordNotDestroyed) { run.destroy! }
    DecisionTrail.create!(translation_run: run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x')
    assert_db_rejects { TranslationRun.where(id: run.id).delete_all }
    child = make_run(run_type: 'challenge', parent_run: make_run)
    assert_db_rejects { TranslationRun.where(id: child.parent_run_id).delete_all }
  end
end
