require 'test_helper'

class AdminTranslationRunsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  VERSE = 'בְּרֵאשִׁית בָּרָא אֱלֹהִים'.freeze

  setup do
    ActiveRecord::Base.connection.reset_pk_sequence!('translation_runs')
    @admin = User.create!(email: 'admin@example.com', password: 'password123', confirmed_at: Time.current)
    @admin.update_columns(role: User.roles[:admin])
    @user = User.create!(email: 'user@example.com', password: 'password123', confirmed_at: Time.current)
    @verse = make_verse(content: VERSE)
    @w = run_world
  end

  def original_params(**o)
    { translation_run: { run_type: 'original', corpus: 'Hebrew OT', source_id: @w[:source].id, book_id: @w[:book].id,
                         unit_group: 1, unit: '1', assigned_bots: ['', 'Translator', 'Judge'], notes: 'First run' }.merge(o) }
  end

  test 'Operations lists Translation Runs first; the index and pages render without verse text' do
    sign_in @admin
    run = make_run(text_content: @verse, status: 'in_progress')
    get admin_translation_runs_path
    assert_response :success
    ops = css_select('li.menu-item').find { |li| li.at_css('a.menu-toggle div')&.text == 'Operations' }
    assert_equal ['Translation Runs', 'Decision Trail'], ops.css('ul.menu-sub a div').map(&:text)
    assert_match 'GEN 1:1 (MT_WLC)', response.body
    refute_match VERSE, response.body
    get admin_translation_run_path(run)
    assert_response :success
    refute_match VERSE, response.body
    assert_select "a[href='#{admin_text_content_path(@verse)}']"
  end

  test 'an admin creates an original run by source, book, chapter and verse' do
    sign_in @admin
    get new_admin_translation_run_path
    assert_response :success
    post admin_translation_runs_path, params: original_params
    run = TranslationRun.sole
    assert_redirected_to admin_translation_run_path(run)
    assert_equal ['TR-001', 'original', 'queued', 'Hebrew OT', @verse.id, @w[:source].id, %w[Translator Judge], 'First run', @admin],
                 [run.translation_run_id, run.run_type, run.status, run.corpus, run.text_content_id, run.source_id, run.assigned_bots, run.notes, run.created_by]
    assert_nil run.parent_run_id
  end

  test 'creation refuses a missing verse, an unbound source, and mixed corpora; nothing is written' do
    sign_in @admin
    post admin_translation_runs_path, params: original_params(unit: '99')
    assert_response :unprocessable_entity
    post admin_translation_runs_path, params: original_params(corpus: 'Quran')
    assert_response :unprocessable_entity
    assert_match(/not an active Corpus Sources binding/, response.body)
    CorpusSource.active_for_corpus('Hebrew OT').first.retire!
    post admin_translation_runs_path, params: original_params
    assert_response :unprocessable_entity
    assert_equal 0, TranslationRun.count
  end

  test 'a challenge inherits corpus, verse and source from the run it disputes' do
    sign_in @admin
    original = make_run(text_content: @verse, status: 'approved')
    post admin_translation_runs_path, params: { translation_run: { run_type: 'challenge', parent_run_id: original.id, corpus: 'Quran', source_id: 0, unit: '77', notes: 'Disputed' } }
    challenge = TranslationRun.order(:id).last
    assert_equal ['challenge', original.id, 'Hebrew OT', @verse.id, @w[:source].id, 'queued'],
                 [challenge.run_type, challenge.parent_run_id, challenge.corpus, challenge.text_content_id, challenge.source_id, challenge.status]
    assert_equal 'approved', original.reload.status
    get admin_translation_run_path(original)
    assert_match challenge.translation_run_id, response.body

    assert_no_difference -> { TranslationRun.count } do
      post admin_translation_runs_path, params: { translation_run: { run_type: 'challenge', parent_run_id: '', notes: 'no parent' } }
    end
    assert_response :unprocessable_entity
  end

  test 'admin overrides: any status, round, assignments, tokens and timestamps on the same row; identity stays fixed' do
    sign_in @admin
    run = make_run(text_content: @verse)
    get edit_admin_translation_run_path(run)
    assert_response :success
    other_verse = make_verse(verse: '2')
    put admin_translation_run_path(run), params: { translation_run: {
      status: 'escalated', current_round: 2, assigned_bots: ['', 'Manager'], started_at: '2026-11-25 09:00', completed_at: '',
      notes: 'Override', token_counts_json: '{"Judge": {"input_tokens": 9, "output_tokens": 1, "calls": 1}}',
      translation_run_id: 'TR-099', run_type: 'challenge', parent_run_id: run.id, corpus: 'Quran', text_content_id: other_verse.id, source_id: 0
    } }
    run.reload
    assert_equal ['TR-001', 'escalated', 2, %w[Manager], 'Override', 'original', nil, 'Hebrew OT', @verse.id],
                 [run.translation_run_id, run.status, run.current_round, run.assigned_bots, run.notes, run.run_type, run.parent_run_id, run.corpus, run.text_content_id]
    assert_equal({ 'Judge' => { 'input_tokens' => 9, 'output_tokens' => 1, 'calls' => 1 } }, run.token_counts)
    assert_equal 1, TranslationRun.count
    # admins can also reopen a final run, which bots cannot
    put admin_translation_run_path(run), params: { translation_run: { status: 'in_progress' } }
    assert_equal 'in_progress', run.reload.status
  end

  test 'invalid overrides re-render and change nothing' do
    sign_in @admin
    run = make_run(text_content: @verse)
    put admin_translation_run_path(run), params: { translation_run: { status: 'open' } }
    assert_response :unprocessable_entity
    put admin_translation_run_path(run), params: { translation_run: { current_round: 3 } }
    assert_response :unprocessable_entity
    put admin_translation_run_path(run), params: { translation_run: { token_counts_json: '{nope' } }
    assert_response :unprocessable_entity
    put admin_translation_run_path(run), params: { translation_run: { assigned_bots: ['Wizard'] } }
    assert_response :unprocessable_entity
    assert_equal ['queued', 1, {}, []], run.reload.values_at(:status, :current_round, :token_counts, :assigned_bots)
  end

  test 'runs cannot be deleted from the dashboard' do
    sign_in @admin
    run = make_run(text_content: @verse)
    assert_no_difference -> { TranslationRun.count } do
      assert_raises(ActionController::RoutingError) { delete admin_translation_run_path(run) }
    end
  end

  test 'a non-admin and a signed-out visitor can neither read nor write' do
    run = make_run(text_content: @verse)
    sign_in @user
    assert_no_difference -> { TranslationRun.count } do
      post admin_translation_runs_path, params: original_params
    end
    put admin_translation_run_path(run), params: { translation_run: { status: 'approved' } }
    get admin_translation_run_path(run)
    assert_equal 'queued', run.reload.status
    refute_match 'GEN 1:1', response.body
    sign_out @user
    post admin_translation_runs_path, params: original_params
    assert_equal 1, TranslationRun.count
  end

  test 'the Grok Bot form offers the Manager and the three new scopes' do
    sign_in @admin
    get new_admin_grok_bot_connection_path
    assert_select 'select#grok_bot_connection_bot_name option[value=Manager]'
    %w[translation_runs translation_runs_write verse_write].each { |s| assert_select "input[value=#{s}]" }
    assert_difference -> { GrokBotConnection.count }, 1 do
      post admin_grok_bot_connections_path, params: { grok_bot_connection: { name: 'W', enabled: '1', bot_name: 'Judge', scopes: ['', 'verse_write'] } }
    end
    assert_equal ['Judge', %w[verse_write]], GrokBotConnection.find_by!(name: 'W').values_at(:bot_name, :scopes)
    post admin_grok_bot_connections_path, params: { grok_bot_connection: { name: 'M', enabled: '1', bot_name: 'Manager', scopes: ['', 'verse_write', 'translation_runs'] } }
    assert_equal ['Manager', %w[verse_write translation_runs]], GrokBotConnection.find_by!(name: 'M').values_at(:bot_name, :scopes)
  end
end
