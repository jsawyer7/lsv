require 'test_helper'

# One test per line of the "LSV Translation Runs" spec. IDs match docs/spec_checklist.md.
class TranslationRunsSpecTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  VERSE = 'בְּרֵאשִׁית בָּרָא אֱלֹהִים'.freeze

  setup do
    ActiveRecord::Base.connection.reset_pk_sequence!('translation_runs')
    @verse = make_verse(content: VERSE)
    @w = run_world
    @run = make_run(text_content: @verse)
    # Bots only READ runs. The Manager alone can set one field (the outcome) and write the final verse.
    @bots = %w[Lexicon Book\ Owner Translator Rules\ Checker Judge].to_h { |b| [b, bot_connection(b, %w[translation_runs decision_trail_write])] }
    @manager = bot_connection('Manager', %w[translation_runs translation_runs_write verse_write])
    @reader = bot_connection(nil, %w[translation_runs])
  end

  def run_row(**a)
    make_run(**{ text_content: @verse }.merge(a))
  end

  # The Manager records the outcome over MCP (the only run field a bot can change).
  def outcome(to, run: @run, **extra)
    mcp(@manager, 'update_translation_run', { translation_run_id: run.translation_run_id, status: to }.merge(extra))
  end

  def judge_rules!(run = @run, round: run.current_round)
    DecisionTrail.create!(translation_run: run, bot_name: 'Judge', round_number: round, output_type: 'ruling', output_text: 'Ruling.')
  end

  def get_run(run = @run)
    mcp_data(@reader, 'get_translation_run', { translation_run_id: run.translation_run_id })['translation_run']
  end

  test 'TR-1.1 the left admin panel has an Operations menu option' do
    sign_in spec_admin
    get admin_translation_runs_path
    assert_response :success
    assert_includes css_select('a.menu-toggle div').map(&:text), 'Operations'
    assert_includes menu_group('Operations')['class'], 'open'
    assert_empty menu_items('Operations') & menu_items('Data Tables')
  end

  test 'TR-1.2 within Operations there is a Translation Runs table for translation work' do
    assert TranslationRun.table_exists?
    sign_in spec_admin
    get admin_translation_runs_path
    assert_equal 'Translation Runs', menu_items('Operations').first
    assert_select "li.menu-item.active a[href='#{admin_translation_runs_path}']"
    assert_match @run.translation_run_id, response.body
  end

  test 'TR-1.3 run types are a single extension point so future non-translation bot work can add its own later' do
    assert_equal %w[original challenge], TranslationRun::RUN_TYPES
    assert_match(/run_type.*original.*challenge/m, check_constraints(TranslationRun))
    schema = LsvMcp::Tools::ListTranslationRuns.input_schema.to_h
    assert_equal TranslationRun::RUN_TYPES, schema[:properties][:run_type][:enum], 'tools take their run types from the model constant'
    refute TranslationRun.new(run_type: 'summarise', corpus: 'Hebrew OT', source: @w[:source], text_content: @verse).valid?
  end

  test 'TR-2.1 translation_run_id is a stable TR-001 id' do
    assert_equal 'TR-001', @run.translation_run_id
    assert_equal 'TR-002', run_row.translation_run_id
    refute TranslationRun.new(translation_run_id: 'TR-1', corpus: 'Hebrew OT', source: @w[:source], text_content: @verse).valid?
    db_rejects { @run.update_columns(translation_run_id: 'BAD') }
    assert_raises(ActiveRecord::StatementInvalid) { TranslationRun.new(translation_run_id: 'BAD', run_type: 'original', corpus: 'Hebrew OT', source_id: @w[:source].id, text_content_id: @verse.id).save!(validate: false) }
    assert_match(/\^TR-/, check_constraints(TranslationRun))
    assert_includes index_columns(TranslationRun, unique: true), ['translation_run_id']
  end

  test 'TR-2.2 run_type is original or challenge' do
    assert_equal 'original', @run.run_type
    assert_equal 'challenge', run_row(run_type: 'challenge', parent_run: @run).run_type
    refute TranslationRun.new(run_type: 'review', corpus: 'Hebrew OT', source: @w[:source], text_content: @verse).valid?
    db_rejects { TranslationRun.connection.execute("INSERT INTO translation_runs (translation_run_id, run_type, corpus, text_content_id, source_id, status, created_at, updated_at) VALUES ('TR-900', 'review', 'Hebrew OT', '#{@verse.id}', #{@w[:source].id}, 'queued', now(), now())") }
  end

  test 'TR-2.3 parent_run_id is a nullable FK to translation_runs, required for challenges and pointing to the disputed run' do
    assert TranslationRun.columns_hash['parent_run_id'].null
    assert TranslationRun.connection.foreign_keys(:translation_runs).any? { |fk| fk.column == 'parent_run_id' && fk.to_table == 'translation_runs' }
    assert_nil @run.parent_run_id
    challenge = run_row(run_type: 'challenge', parent_run: @run)
    assert_equal @run, challenge.parent_run
    refute TranslationRun.new(run_type: 'challenge', corpus: 'Hebrew OT', source: @w[:source], text_content: @verse).valid?, 'a challenge needs a parent'
    refute TranslationRun.new(run_type: 'original', parent_run: @run, corpus: 'Hebrew OT', source: @w[:source], text_content: @verse).valid?, 'an original has none'
    assert_match(/run_type.*challenge.*parent_run_id IS NOT NULL/m, check_constraints(TranslationRun))
    other_verse = make_verse(verse: '2')
    refute TranslationRun.new(run_type: 'challenge', parent_run: @run, corpus: 'Hebrew OT', source: @w[:source], text_content: other_verse).valid?, 'disputes the same verse'
    db_rejects { @run.update_columns(parent_run_id: @run.id) }
  end

  test 'TR-2.4 corpus is Hebrew OT, Greek OT/LXX, Greek NT or Quran' do
    assert_equal ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran'], TranslationRun::CORPORA
    refute TranslationRun.new(corpus: 'Bible', source: @w[:source], text_content: @verse).valid?
    refute TranslationRun.new(corpus: 'Greek OT (LXX)', source: @w[:source], text_content: @verse).valid?
    assert_match(/Hebrew OT.*Greek OT\/LXX.*Greek NT.*Quran/m, check_constraints(TranslationRun))
    assert_equal 'Hebrew OT', get_run['corpus']
  end

  test 'TR-2.5 text_content_id is a foreign key to Text Contents' do
    assert TranslationRun.connection.foreign_keys(:translation_runs).any? { |fk| fk.column == 'text_content_id' && fk.to_table == 'text_contents' }
    assert_equal :uuid, TranslationRun.columns_hash['text_content_id'].type
    refute TranslationRun.columns_hash['text_content_id'].null
    assert_equal @verse, @run.text_content
    assert_raises(ActiveRecord::InvalidForeignKey) { TranslationRun.new(translation_run_id: 'TR-901', run_type: 'original', corpus: 'Hebrew OT', source_id: @w[:source].id, text_content_id: SecureRandom.uuid).save!(validate: false) }
  end

  test 'TR-2.6 source_id is a foreign key to Sources, the verse source, bound to the corpus' do
    assert TranslationRun.connection.foreign_keys(:translation_runs).any? { |fk| fk.column == 'source_id' && fk.to_table == 'sources' }
    refute TranslationRun.columns_hash['source_id'].null
    assert_equal @w[:source], @run.source
    other = Source.unscoped.create!(code: 'MT_OTHER', name: 'Other', language: @w[:language])
    refute TranslationRun.new(corpus: 'Hebrew OT', source: other, text_content: @verse).valid?, 'must be the verse source'
    unbound = make_verse(verse: '5', source: other)
    refute TranslationRun.new(corpus: 'Hebrew OT', source: other, text_content: unbound).valid?, 'must be a Corpus Sources binding'
    assert_raises(ActiveRecord::InvalidForeignKey) { TranslationRun.new(translation_run_id: 'TR-902', run_type: 'original', corpus: 'Hebrew OT', source_id: 0, text_content_id: @verse.id).save!(validate: false) }
  end

  test 'TR-2.7 status is queued, in_progress, rules_review, judge_review, escalated, approved or rejected' do
    assert_equal %w[queued in_progress rules_review judge_review escalated approved rejected], TranslationRun::STATUSES
    assert_equal 'queued', @run.status
    TranslationRun::STATUSES.each { |s| assert run_row(status: s).persisted?, s }
    refute TranslationRun.new(corpus: 'Hebrew OT', source: @w[:source], text_content: @verse, status: 'open').valid?
    db_rejects { @run.update_columns(status: 'open') }
    assert_match(/queued.*in_progress.*rules_review.*judge_review.*escalated.*approved.*rejected/m, check_constraints(TranslationRun))
  end

  test 'TR-2.8 current_round is an integer; at most 2 rounds before the run escalates to Jeff' do
    assert_equal :integer, TranslationRun.columns_hash['current_round'].type
    assert_equal [1, 2], [@run.current_round, TranslationRun::MAX_ROUNDS]
    db_rejects { @run.update_columns(current_round: 3) }
    refute run_row.dup.tap { |r| r.current_round = 3 }.valid?
    # the app moves the run (bots cannot): going back starts round 2, and a third round escalates to Jeff
    @run.advance!('in_progress')
    @run.advance!('rules_review')
    assert_equal 2, @run.advance!('in_progress')[:current_round]
    assert_equal 2, get_run['current_round']
    @run.advance!('rules_review')
    @run.advance!('judge_review')
    res = @run.advance!('in_progress')
    assert_equal ['escalated', 2, true], [res[:status], res[:current_round], res[:auto_escalated]]
    assert_equal 'escalated', get_run['status']
    assert outcome('approved').first, 'an escalated run is Jeff\'s: no bot can approve it'
    assert_equal 2, @run.reload.current_round
  end

  test 'TR-2.9 assigned_bots lists the bots on the run' do
    assert TranslationRun.columns_hash['assigned_bots'].array
    assert_equal [], @run.assigned_bots
    run = run_row(assigned_bots: %w[Translator Judge Manager])
    assert_equal %w[Translator Judge Manager], get_run(run)['assigned_bots']
    refute run.update(assigned_bots: ['Wizard'])
    db_rejects { run.update_columns(assigned_bots: ['Wizard']) }
    refute_includes LsvMcp::Tools::UpdateTranslationRun.input_schema.to_h[:properties].keys.map(&:to_s), 'assigned_bots'
  end

  test 'TR-2.10 token_counts stores per-bot usage' do
    assert_equal :jsonb, TranslationRun.columns_hash['token_counts'].type
    assert_equal({}, @run.token_counts)
    # token usage is recorded by the app layer (add_tokens!); bots can read it but not report it
    @run.add_tokens!('Judge', input_tokens: 100, output_tokens: 20)
    @run.add_tokens!('Judge', input_tokens: 5, output_tokens: 0)
    @run.add_tokens!('Translator', input_tokens: 7, output_tokens: 3)
    assert outcome('approved', input_tokens: 1).first, 'the outcome tool takes no token counts'
    assert mcp(@bots['Judge'], 'update_translation_run', { translation_run_id: 'TR-001', input_tokens: 1 }).first
    assert_equal({ 'Judge' => { 'input_tokens' => 105, 'output_tokens' => 20, 'calls' => 2 }, 'Translator' => { 'input_tokens' => 7, 'output_tokens' => 3, 'calls' => 1 } }, get_run['token_counts'])
    refute @run.reload.update(token_counts: { 'Judge' => { 'input_tokens' => -1 } })
    db_rejects { @run.update_columns(token_counts: [1].to_json) }
  end

  test 'TR-2.11 started_at is set when the run starts' do
    assert_nil @run.started_at
    @run.advance!('in_progress')
    assert_in_delta Time.current.to_f, @run.reload.started_at.to_f, 10
    first = @run.started_at
    @run.advance!('rules_review')
    @run.advance!('in_progress')
    assert_equal first, @run.reload.started_at, 'only the first start is recorded'
  end

  test 'TR-2.12 completed_at is set when the run is approved or rejected' do
    approved = run_row(status: 'judge_review')
    assert_nil approved.completed_at
    judge_rules!(approved)
    refute outcome('approved', run: approved).first
    assert_in_delta Time.current.to_f, approved.reload.completed_at.to_f, 10
    rejected = run_row(status: 'judge_review')
    judge_rules!(rejected)
    refute outcome('rejected', run: rejected).first
    refute_nil rejected.reload.completed_at
    escalated = run_row(status: 'in_progress')
    escalated.advance!('escalated')
    assert_nil escalated.reload.completed_at, 'an escalated run is not complete'
  end

  test 'TR-2.13 created_by is the admin who created the run' do
    sign_in spec_admin
    post admin_translation_runs_path, params: { translation_run: { run_type: 'original', corpus: 'Hebrew OT', source_id: @w[:source].id, book_id: @w[:book].id, unit_group: 1, unit: '1' } }
    created = TranslationRun.order(:id).last
    assert_equal spec_admin, created.created_by
    assert_equal 'bigint', TranslationRun.columns_hash['created_by_id'].sql_type
    assert TranslationRun.connection.foreign_keys(:translation_runs).any? { |fk| fk.column == 'created_by_id' && fk.to_table == 'users' }
  end

  test 'TR-2.14 notes holds free text set by admins' do
    assert_equal :text, TranslationRun.columns_hash['notes'].type
    sign_in spec_admin
    put admin_translation_run_path(@run), params: { translation_run: { notes: 'Check the preposition.' } }
    assert_equal 'Check the preposition.', @run.reload.notes
    assert_equal 'Check the preposition.', get_run['notes']
    refute_includes LsvMcp::Tools::UpdateTranslationRun.input_schema.to_h[:properties].keys.map(&:to_s), 'notes'
  end

  test 'TR-3.1 each run points to exactly one Text Contents row' do
    refute TranslationRun.columns_hash['text_content_id'].null
    assert_equal 1, TranslationRun.column_names.grep(/text_content/).size
    assert_equal @verse, @run.text_content
    refute TranslationRun.new(corpus: 'Hebrew OT', source: @w[:source]).valid?
    assert_equal @verse.id, get_run['text_content_id']
    refute @run.reload.update(text_content_id: make_verse(verse: '2').id)
  end

  test 'TR-3.2 after Judge approval the Manager writes the final verse to lsv_literal_reconstruction' do
    @run.advance!('in_progress')
    @run.advance!('rules_review')
    @run.advance!('judge_review')
    before = mcp(@manager, 'write_final_verse', { translation_run_id: 'TR-001', verse_text: 'Too early.' })
    assert before.first, 'not before approval'
    assert_nil TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction
    assert outcome('approved').first, 'the Manager cannot approve before the Judge has ruled'
    assert_equal 'judge_review', @run.reload.status
    assert mcp(@bots['Judge'], 'update_translation_run', { translation_run_id: 'TR-001', status: 'approved' }).first, 'the Judge has no such tool'
    judge_rules!
    refute outcome('approved').first
    error, got = mcp(@manager, 'write_final_verse', { translation_run_id: 'TR-001', verse_text: 'In beginning God created' })
    refute error, got
    after = TextContent.unscoped.find(@verse.id)
    assert_equal ['In beginning God created', VERSE], [after.lsv_literal_reconstruction, after.content]
    assert mcp(@bots['Judge'], 'write_final_verse', { translation_run_id: 'TR-001', verse_text: 'x' }).first, 'only the Manager'
    assert_equal 'In beginning God created', TextContent.unscoped.find(@verse.id).lsv_literal_reconstruction
  end

  test 'TR-3.3 verse text is not stored in Operations (no verse columns; runs, tool answers and the audit log carry no verse text)' do
    assert_empty TranslationRun.column_names.grep(/verse|lsv_literal|content_text|translation_text/)
    sign_in spec_admin
    get admin_translation_run_path(@run)
    refute_includes response.body, VERSE
    text = mcp(@reader, 'get_translation_run', { translation_run_id: 'TR-001' }).last.to_json
    refute_includes text, VERSE
    refute_includes mcp(@reader, 'list_translation_runs').last.to_json, VERSE
    @run.update!(status: 'approved')
    mcp_data(@manager, 'write_final_verse', { translation_run_id: 'TR-001', verse_text: 'Secret final verse' })
    logged = @manager.tool_calls.where(tool_name: 'write_final_verse').last
    refute_includes logged.arguments.to_json, 'Secret final verse'
    refute_includes mcp(@reader, 'get_translation_run', { translation_run_id: 'TR-001' }).last.to_json, 'Secret final verse'
    assert_equal 'GEN 1:1 (MT_WLC)', get_run['verse'], 'a reference, not the text'
  end

  test 'TR-3.4 the Decision Trail table is specced separately and linked to runs' do
    assert DecisionTrail.table_exists?
    assert DecisionTrail.connection.foreign_keys(:decision_trails).any? { |fk| fk.to_table == 'translation_runs' }
    assert_equal :has_many, TranslationRun.reflect_on_association(:decision_trails).macro
    DecisionTrail.create!(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'x')
    assert_equal 1, @run.decision_trails.count
  end

  test 'TR-4.1 translation_run_id is immutable' do
    refute @run.update(translation_run_id: 'TR-099')
    db_rejects { @run.update_columns(translation_run_id: 'TR-099') }
    db_rejects { TranslationRun.where(id: @run.id).update_all(translation_run_id: 'TR-099') }
    sign_in spec_admin
    put admin_translation_run_path(@run), params: { translation_run: { translation_run_id: 'TR-099', status: 'in_progress' } }
    assert_equal ['TR-001', 'in_progress'], @run.reload.values_at(:translation_run_id, :status)
  end

  test 'TR-4.2 a status change updates the same row' do
    id = @run.id
    stamp = @run.updated_at
    travel 1.minute do
      assert_equal 'in_progress', @run.advance!('in_progress')[:status]
    end
    assert_equal 1, TranslationRun.count
    assert_equal [id, 'in_progress'], TranslationRun.sole.values_at(:id, :status)
    assert_operator TranslationRun.sole.updated_at, :>, stamp
    @run.advance!('rules_review')
    @run.advance!('judge_review')
    judge_rules!
    assert_equal 'approved', outcome('approved').last['translation_run']['status']
    assert_equal [id, 1, 'approved'], [TranslationRun.sole.id, TranslationRun.count, TranslationRun.sole.status]
  end

  test 'TR-4.3 a challenge is a new row that points at the disputed run via parent_run_id' do
    @run.advance!('in_progress')
    original_status = @run.reload.status
    sign_in spec_admin
    post admin_translation_runs_path, params: { translation_run: { run_type: 'challenge', parent_run_id: @run.id, notes: 'Disputed' } }
    challenge = TranslationRun.order(:id).last
    assert_equal 2, TranslationRun.count
    assert_equal [@run.id, 'challenge', 'queued'], [challenge.parent_run_id, challenge.run_type, challenge.status]
    assert_equal original_status, @run.reload.status, 'the disputed run is left as it was'
    assert_equal [challenge.translation_run_id], get_run['challenges']
    assert_equal 'TR-001', get_run(challenge)['parent_run_id']
  end

  test 'TR-5.1 bots only read runs via MCP; the Manager alone can set one field, the outcome (status approved or rejected)' do
    # Jeff: Translation Runs are read-only for bots; the Manager may update the status once the run is complete.
    @bots.each_value { |b| assert_equal %w[get_translation_run list_translation_runs], tool_names(b).grep(/translation_run/).sort }
    assert_equal %w[get_translation_run list_translation_runs update_translation_run], tool_names(@manager).grep(/translation_run/).sort
    assert_equal 'queued', get_run['status']
    assert_equal %w[status translation_run_id], LsvMcp::Tools::UpdateTranslationRun.input_schema.to_h[:properties].keys.map(&:to_s).sort
    assert_equal %w[approved rejected], LsvMcp::Tools::UpdateTranslationRun.input_schema.to_h.dig(:properties, :status, :enum).sort
    # the status and tokens are the app's: nothing but the outcome moves over MCP
    @run.advance!('in_progress')
    assert_equal ['TR-001'], mcp_data(@reader, 'list_translation_runs', { status: 'in_progress' })['translation_runs'].map { |r| r['translation_run_id'] }
    assert outcome('in_progress').first
    assert outcome('escalated').first
    assert outcome('approved').first, 'only from judge_review, after the Judge has ruled'
    assert_equal ['in_progress', {}], @run.reload.values_at(:status, :token_counts)
  end

  test 'TR-5.2 bots can never delete runs or alter parent_run_id' do
    challenge = run_row(run_type: 'challenge', parent_run: @run)
    all = bot_connection('Manager', GrokBotConnection::SCOPES.keys)
    %w[delete_translation_run destroy_translation_run remove_translation_run update_parent_run set_parent_run reparent_translation_run].each do |name|
      assert mcp(all, name, { translation_run_id: challenge.translation_run_id, parent_run_id: 'TR-999' }).first, name
    end
    challenge.update!(status: 'judge_review')
    judge_rules!(challenge)
    error, = outcome('approved', run: challenge, parent_run_id: 'TR-001')
    assert error, 'parent_run_id is not an input'
    assert_equal 'judge_review', challenge.reload.status
    db_rejects { TranslationRun.where(id: challenge.id).update_all(parent_run_id: nil, run_type: 'original') }
    db_rejects { TranslationRun.where(id: challenge.id).update_all(parent_run_id: run_row.id) }
    db_rejects { TranslationRun.where(id: challenge.id).delete_all }
    assert_equal @run.id, challenge.reload.parent_run_id
    assert_equal 2, TranslationRun.count
  end

  test 'TR-5.3 admin overrides happen only through the dashboard' do
    approved = run_row(status: 'approved')
    sign_in spec_admin
    put admin_translation_run_path(approved), params: { translation_run: { status: 'in_progress', current_round: 2, assigned_bots: ['', 'Judge'], notes: 'Reopened by admin' } }
    approved.reload
    assert_equal ['in_progress', 2, ['Judge'], 'Reopened by admin'], [approved.status, approved.current_round, approved.assigned_bots, approved.notes]
    assert outcome('rejected', run: run_row(status: 'approved')).first, 'a bot cannot reopen a final run'
    assert outcome('approved', run: run_row(status: 'rejected')).first
    sign_out spec_admin
    sign_in spec_member
    put admin_translation_run_path(approved), params: { translation_run: { status: 'queued' } }
    assert_equal 'in_progress', approved.reload.status
    sign_out spec_member
    put admin_translation_run_path(approved), params: { translation_run: { status: 'queued' } }
    assert_equal 'in_progress', approved.reload.status
    assert_empty LsvMcp::Server::TOOLS.map(&:tool_name).grep(/override/)
  end

  test 'TR-6.1 every read goes through MCP' do
    routes_for('translation_run').each { |_verb, path| assert path.start_with?('/admin'), path }
    assert_equal @run.translation_run_id, get_run['translation_run_id']
    assert_equal 1, mcp_data(@reader, 'list_translation_runs')['total']
    assert mcp(bot_connection(nil, %w[scripture]), 'get_translation_run', { translation_run_id: 'TR-001' }).first, 'needs the translation_runs scope'
  end

  test 'TR-6.2 nothing may be cached (server side): no-store and no validators' do
    get_run
    no_cache_headers!
    mcp_data(@reader, 'list_translation_runs')
    no_cache_headers!
    @run.update!(status: 'judge_review')
    judge_rules!
    refute outcome('approved').first
    no_cache_headers!
    assert_equal 'approved', TranslationRun.sole.status
  end
end
