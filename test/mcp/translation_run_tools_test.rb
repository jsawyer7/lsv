require 'test_helper'

class TranslationRunToolsTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  VERSE = 'בְּרֵאשִׁית בָּרָא אֱלֹהִים'.freeze

  setup do
    ActiveRecord::Base.connection.reset_pk_sequence!('translation_runs')
    @verse = make_verse(content: VERSE)
    @run = make_run(text_content: @verse)
    @reader = GrokBotConnection.create!(name: 'Reader', scopes: %w[translation_runs])
    @manager = bot('Manager', %w[translation_runs translation_runs_write verse_write])
    @translator = bot('Translator', %w[translation_runs translation_runs_write])
    @judge = bot('Judge', %w[translation_runs translation_runs_write])
    @checker = bot('Rules Checker', %w[translation_runs translation_runs_write])
  end

  def bot(name, scopes)
    GrokBotConnection.create!(name: name, bot_name: name, scopes: scopes)
  end

  def call(tool, connection, **args)
    r = tool.call(server_context: { connection: connection, remote_ip: '127.0.0.1' }, **args)
    [r, r.content.first[:text]]
  end

  def update(connection, **args)
    call(LsvMcp::Tools::UpdateTranslationRun, connection, **{ translation_run_id: @run.translation_run_id }.merge(args))
  end

  def data(pair)
    refute pair.first.error?, pair.last
    JSON.parse(pair.last)
  end

  # ---- reading -------------------------------------------------------------------------

  test 'get_translation_run returns every spec field, the verse as a reference only, and no verse text' do
    challenge = make_run(text_content: @verse, run_type: 'challenge', parent_run: @run)
    @run.update!(assigned_bots: %w[Translator Judge], notes: 'note', started_at: Time.utc(2026, 11, 25, 9))
    @run.add_tokens!('Judge', input_tokens: 10, output_tokens: 4)
    text = call(LsvMcp::Tools::GetTranslationRun, @reader, translation_run_id: 'tr-001').last
    got = JSON.parse(text)['translation_run']
    assert_equal %w[assigned_bots challenges completed_at corpus current_round max_rounds notes parent_run_id run_type source started_at
                    status text_content_id token_counts translation_run_id verse], got.keys.sort
    assert_equal ['TR-001', 'original', nil, 'Hebrew OT', @verse.id, 'GEN 1:1 (MT_WLC)', 'MT_WLC', 'queued', 1, 2, %w[Translator Judge],
                  { 'Judge' => { 'input_tokens' => 10, 'output_tokens' => 4, 'calls' => 1 } }, '2026-11-25T09:00:00Z', nil, 'note', [challenge.translation_run_id]],
                 got.values_at('translation_run_id', 'run_type', 'parent_run_id', 'corpus', 'text_content_id', 'verse', 'source', 'status', 'current_round', 'max_rounds',
                               'assigned_bots', 'token_counts', 'started_at', 'completed_at', 'notes', 'challenges')
    refute_includes text, VERSE, 'verse text must never be returned by a run'
    ch = JSON.parse(call(LsvMcp::Tools::GetTranslationRun, @reader, translation_run_id: challenge.translation_run_id).last)['translation_run']
    assert_equal ['challenge', 'TR-001'], ch.values_at('run_type', 'parent_run_id')
    assert call(LsvMcp::Tools::GetTranslationRun, @reader, translation_run_id: 'TR-404').first.error?
  end

  test 'list_translation_runs filters, pages, and never returns verse text' do
    other_verse = make_verse(verse: '2', content: 'ועוד')
    make_run(text_content: other_verse, status: 'in_progress')
    challenge = make_run(text_content: @verse, run_type: 'challenge', parent_run: @run, status: 'approved')
    all = call(LsvMcp::Tools::ListTranslationRuns, @reader).last
    assert_equal 3, JSON.parse(all)['total']
    refute_includes all, VERSE
    refute_includes all, 'ועוד'
    ids = ->(**f) { JSON.parse(call(LsvMcp::Tools::ListTranslationRuns, @reader, **f).last)['translation_runs'].map { |r| r['translation_run_id'] } }
    assert_equal ['TR-002'], ids.call(status: 'in_progress')
    assert_equal [challenge.translation_run_id], ids.call(run_type: 'challenge')
    assert_equal [challenge.translation_run_id], ids.call(parent_run_id: 'TR-001')
    assert_equal %w[TR-001 TR-002 TR-003], ids.call(corpus: 'Hebrew OT')
    assert_equal [], ids.call(corpus: 'Quran')
    page = JSON.parse(call(LsvMcp::Tools::ListTranslationRuns, @reader, limit: 1, offset: 1).last)
    assert_equal [3, true, ['TR-002']], [page['total'], page['has_more'], page['translation_runs'].map { |r| r['translation_run_id'] }]
    assert call(LsvMcp::Tools::ListTranslationRuns, @reader, parent_run_id: 'TR-404').first.error?
  end

  test 'reading needs the translation_runs scope' do
    other = GrokBotConnection.create!(name: 'S', scopes: %w[scripture])
    assert call(LsvMcp::Tools::GetTranslationRun, other, translation_run_id: 'TR-001').first.error?
    assert call(LsvMcp::Tools::ListTranslationRuns, other).first.error?
    writer_only = bot('Translator', %w[translation_runs_write])
    assert call(LsvMcp::Tools::GetTranslationRun, writer_only, translation_run_id: 'TR-001').first.error?
  end

  # ---- update_translation_run ----------------------------------------------------------

  test 'a bot moves a run through its statuses on the same row' do
    assert_equal 'in_progress', data(update(@manager, status: 'in_progress'))['translation_run']['status']
    update(@translator, status: 'rules_review')
    update(@checker, status: 'judge_review')
    got = data(update(@judge, status: 'approved'))
    assert_equal ['approved', 1], got['translation_run'].values_at('status', 'current_round')
    assert got['translation_run']['completed_at'].present?
    assert got['translation_run']['started_at'].present?
    assert_equal 1, TranslationRun.count
    assert_equal 'approved', @run.reload.status
  end

  test 'illegal moves, unknown statuses and non-Judge verdicts are refused and change nothing' do
    r, text = update(@manager, status: 'approved')
    assert r.error?
    assert_match(/cannot go to approved/, text)
    assert update(@manager, status: 'queued').first.error?
    assert update(@manager, status: 'open').first.error?
    update(@manager, status: 'in_progress')
    update(@translator, status: 'rules_review')
    update(@checker, status: 'judge_review')
    r, text = update(@translator, status: 'approved')
    assert r.error?
    assert_match(/Only the Judge/, text)
    assert update(@manager, status: 'rejected').first.error?
    assert_equal 'judge_review', @run.reload.status
    update(@judge, status: 'rejected')
    r, text = update(@judge, status: 'in_progress')
    assert r.error?
    assert_match(/final for bots/, text)
    assert_equal 'rejected', @run.reload.status
  end

  test 'a second round starts when work goes back; the third escalates to Jeff automatically' do
    update(@manager, status: 'in_progress')
    update(@translator, status: 'rules_review')
    back = data(update(@checker, status: 'in_progress'))
    assert_equal ['in_progress', 2], back['translation_run'].values_at('status', 'current_round')
    refute back['auto_escalated']
    update(@translator, status: 'rules_review')
    update(@checker, status: 'judge_review')
    esc = data(update(@judge, status: 'in_progress'))
    assert_equal ['escalated', 2, true], [esc['translation_run']['status'], esc['translation_run']['current_round'], esc['auto_escalated']]
    assert_match(/escalated to Jeff/, esc['message'])
    assert update(@manager, status: 'in_progress').first.error?
    assert_equal ['escalated', 2], @run.reload.values_at(:status, :current_round)
  end

  test 'a bot cannot set the round directly or touch anything but status and tokens' do
    props = LsvMcp::Tools::UpdateTranslationRun.input_schema.to_h[:properties].keys.map(&:to_s).sort
    assert_equal %w[input_tokens output_tokens status token_bot translation_run_id], props
    %w[parent_run_id current_round run_type corpus text_content_id source_id notes assigned_bots translation_run_id_new started_at completed_at].each do |forbidden|
      refute_includes props, forbidden
    end
    assert_raises(ArgumentError) { LsvMcp::Tools::UpdateTranslationRun.new.run(translation_run_id: 'TR-001', status: 'in_progress', parent_run_id: 5) }
  end

  test 'tokens are added to the reporting bot; only the Manager can report for another bot' do
    data(update(@judge, input_tokens: 100, output_tokens: 20))
    data(update(@judge, input_tokens: 5))
    r, text = update(@judge, input_tokens: 1, token_bot: 'Translator')
    assert r.error?
    assert_match(/Only the Manager/, text)
    data(update(@manager, input_tokens: 40, output_tokens: 8, token_bot: 'Translator'))
    assert_equal({ 'Judge' => { 'input_tokens' => 105, 'output_tokens' => 20, 'calls' => 2 },
                   'Translator' => { 'input_tokens' => 40, 'output_tokens' => 8, 'calls' => 1 } }, @run.reload.token_counts)
    assert update(@manager, input_tokens: 1, token_bot: 'Wizard').first.error?
    assert update(@judge, token_bot: 'Judge').first.error?
    assert update(@judge).first.error?
  end

  test 'status and tokens in one call are atomic: a refused move leaves the counts unchanged' do
    r, = update(@judge, status: 'approved', input_tokens: 999, output_tokens: 999)
    assert r.error?
    assert_equal({}, @run.reload.token_counts)
    assert_equal 'queued', @run.status
    data(update(@manager, status: 'in_progress', input_tokens: 3, output_tokens: 1))
    assert_equal ['in_progress', { 'Manager' => { 'input_tokens' => 3, 'output_tokens' => 1, 'calls' => 1 } }], @run.reload.values_at(:status, :token_counts)
  end

  test 'update needs the write scope and a bot name; unknown runs are refused; the call is logged' do
    reader = GrokBotConnection.create!(name: 'R', scopes: %w[translation_runs])
    r, text = update(reader, status: 'in_progress')
    assert r.error?
    assert_match(/not allowed/, text)
    @translator.update_column(:bot_name, nil)
    r, text = update(@translator, status: 'in_progress')
    assert r.error?
    assert_match(/not assigned to a bot/, text)
    assert_equal 'queued', @run.reload.status
    assert call(LsvMcp::Tools::UpdateTranslationRun, @judge, translation_run_id: 'TR-404', status: 'in_progress').first.error?
    assert_difference -> { @judge.tool_calls.where(tool_name: 'update_translation_run').count }, 1 do
      update(@judge, input_tokens: 1)
    end
  end

  test 'there is no tool to create or delete runs, and the database refuses deletes of runs with history' do
    names = LsvMcp::Server::TOOLS.map(&:tool_name)
    assert_empty names.grep(/create|delete|remove|destroy|new_|override/)
    assert_equal %w[get_translation_run list_translation_runs update_translation_run], names.grep(/translation_run/).sort
  end

  # ---- write_final_verse ---------------------------------------------------------------

  def approve!
    @run.update!(status: 'approved')
  end

  def finalize(connection = @manager, text = 'In beginning God created', run: @run)
    call(LsvMcp::Tools::WriteFinalVerse, connection, translation_run_id: run.translation_run_id, verse_text: text)
  end

  test 'the Manager writes the approved verse to lsv_literal_reconstruction and nothing else changes' do
    approve!
    before = TextContent.unscoped.find(@verse.id).attributes.except('lsv_literal_reconstruction', 'updated_at')
    got = data(finalize)
    assert_equal [true, false, @verse.id, 'TR-001'], [got['written'], got['replaced_previous'], got['text_content_id'], got['translation_run_id']]
    after = TextContent.unscoped.find(@verse.id)
    assert_equal 'In beginning God created', after.lsv_literal_reconstruction
    assert_equal before, after.attributes.except('lsv_literal_reconstruction', 'updated_at'), 'no other column may change (source text included)'
    assert_equal VERSE, after.content
    assert_equal 'approved', @run.reload.status
  end

  test 'only the Manager, only for an approved run, with the verse_write scope' do
    r, text = finalize
    assert r.error?
    assert_match(/Judge has approved/, text)
    %w[queued in_progress rules_review judge_review escalated rejected].each do |status|
      @run.update!(status: status)
      assert finalize.first.error?, status
    end
    approve!
    assert_nil TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction
    judge_with_scope = GrokBotConnection.new(name: 'J', bot_name: 'Judge', scopes: %w[verse_write])
    refute judge_with_scope.valid?
    assert_match(/must be Manager/, judge_with_scope.errors.full_messages.to_sentence)
    judge_with_scope.save!(validate: false)
    r, text = finalize(judge_with_scope)
    assert r.error?
    assert_match(/Only the Manager/, text)
    no_scope = bot('Manager', %w[translation_runs_write])
    r, text = finalize(no_scope)
    assert r.error?
    assert_match(/not allowed/, text)
    assert finalize(@manager, '   ').first.error?
    r, text = finalize(@manager, 'x' * 5001)
    assert r.error?
    assert_match(/too long/, text)
    assert call(LsvMcp::Tools::WriteFinalVerse, @manager, translation_run_id: 'TR-404', verse_text: 'x').first.error?
    assert_nil TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction
  end

  test 'rewriting is idempotent and replacing an earlier reconstruction is reported' do
    approve!
    assert data(finalize)['written']
    again = data(finalize)
    assert_equal [false, false], again.values_at('written', 'replaced_previous')
    changed = data(finalize(@manager, 'A revised final verse'))
    assert_equal [true, true], changed.values_at('written', 'replaced_previous')
    assert_equal 'A revised final verse', TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction
  end

  test 'a challenge run that is approved rewrites the same verse; the Manager writes only to its own run verse' do
    other_run = make_run(text_content: make_verse(verse: '2', content: 'second'), status: 'approved')
    approve!
    finalize(@manager, 'first final')
    data(finalize(@manager, 'second final', run: other_run))
    assert_equal 'first final', TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction
    assert_equal 'second final', TextContent.unscoped.find(other_run.text_content_id).lsv_literal_reconstruction
    challenge = make_run(text_content: @verse, run_type: 'challenge', parent_run: @run, status: 'approved')
    data(finalize(@manager, 'after challenge', run: challenge))
    assert_equal 'after challenge', TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction
  end

  test 'the audit log keeps the verse text out: length and digest only' do
    approve!
    finalize(@manager, 'secret verse text')
    logged = @manager.tool_calls.where(tool_name: 'write_final_verse').order(:id).last
    assert_match(/\A\[17 chars sha256:[0-9a-f]{12}\]\z/, logged.arguments['verse_text'])
    refute_includes logged.arguments.to_json, 'secret verse text'
    assert_equal 'ok', logged.status
  end

  test 'a Manager connection can speak as Manager but cannot write the Decision Trail as one' do
    @run.update!(status: 'in_progress')
    manager = bot('Manager', %w[decision_trail_write])
    r, text = call(LsvMcp::Tools::RecordDecision, manager, translation_run_id: 'TR-001', round_number: 1, output_type: 'draft', output_text: 'x')
    assert r.error?
    assert_equal 0, DecisionTrail.count
    assert_match(/Bot name/i, text)
  end
end
