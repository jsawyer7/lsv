require 'test_helper'

# A whole "LSV day", played over the real /mcp endpoint by bots in TEAMS (bot groups), each holding its own token,
# exactly as the client described it:
#
#   * Every bot reads everything it needs: Governance (rules, workflow rules, corpus sources), Translation Runs (read-only)
#     and the WHOLE Decision Trail of every run.
#   * Lexicon, Book Owner, Translator, Rules Checker and Judge only APPEND their own Decision Trail rows (no edit, no delete).
#   * The app (here: TranslationRun#advance!) creates runs and moves them through their statuses and rounds.
#   * The Manager can change ONE field of a run, its outcome (approved/rejected), once the Judge has ruled, and is the
#     only one who writes the final verse into Text Contents.lsv_literal_reconstruction.
#   * Permissions come from the bot GROUP (LX, BO, TR, RL, JD, MG): "TR - Translator Team #2" inherits what TR has.
#
#   TR-001  happy path            queued -> in_progress -> rules_review -> judge_review -> (Judge rules) approved -> final verse
#   TR-002  one rework round      the Rules Checker sends it back, round 2 passes (team #2 bots do round 2)
#   TR-003  two failed rounds     escalated to Jeff, final for bots
#   TR-004  challenge of TR-001   a NEW run row; approving it replaces the verse and the old one goes to history
#   TR-005  hostile attempts      every forbidden move is refused and changes nothing
#   TR-006  teams                 a new team member inherits the group; changing the group changes every member
#
# Run it with narration:  SIM_VERBOSE=1 bin/rails test test/simulation
class PipelineSimulationTest < ActionDispatch::IntegrationTest
  self.fixture_table_names = []

  BOTS = ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge', 'Manager'].freeze
  ALL_FIVE_AND_MANAGER = BOTS
  WORKERS = ['Translator', 'Rules Checker', 'Judge', 'Manager'].freeze

  READS = %w[scripture governance book_briefs decision_trail translation_runs].freeze
  # group code => [name, role, scopes]
  GROUPS = {
    'LX' => ['Lexicon Bots', 'Lexicon', READS + %w[decision_trail_write]],
    'BO' => ['Book Owner Bots', 'Book Owner', READS + %w[decision_trail_write]],
    'TR' => ['Translator Bots', 'Translator', READS + %w[decision_trail_write]],
    'RL' => ['Rules Bots', 'Rules Checker', READS + %w[decision_trail_write]],
    'JD' => ['Judge Bots', 'Judge', READS + %w[decision_trail_write]],
    'MG' => ['Manager Bots', 'Manager', READS + %w[translation_runs_write verse_write]]
  }.freeze
  # who -> connection name (the group code is the prefix, the number the team member)
  CONNECTIONS = {
    'Lexicon' => ['LX', 'LX - Lexicon Team #1'], 'Book Owner' => ['BO', 'BO - Book Owner Team #1'],
    'Translator' => ['TR', 'TR - Translator Team #1'], 'Translator #2' => ['TR', 'TR - Translator Team #2'],
    'Rules Checker' => ['RL', 'RL - Rules Team #1'], 'Rules Checker #2' => ['RL', 'RL - Rules Team #2'],
    'Judge' => ['JD', 'JD - Judge Team #1'], 'Manager' => ['MG', 'MG - Manager']
  }.freeze

  SOURCE_TEXT = { '1' => 'בְּרֵאשִׁית בָּרָא אֱלֹהִים', '2' => 'וְהָאָרֶץ הָיְתָה תֹהוּ', '3' => 'וַיֹּאמֶר אֱלֹהִים יְהִי אוֹר' }.freeze
  FINAL = { '1' => 'In beginning created God', '2' => 'And the earth was formless', '3' => 'And said God let there be light' }.freeze

  setup do
    ActiveRecord::Base.connection.reset_pk_sequence!('translation_runs')
    ActiveRecord::Base.connection.reset_pk_sequence!('decision_trails')
    @verses = SOURCE_TEXT.to_h { |v, text| [v, make_verse(verse: v, content: text)] }
    @book = run_world[:book]

    # What the admins prepared before the bots start
    @brief = BookBrief.publish_new!(book: @book, corpus: 'Hebrew OT', brief_text: 'Genesis: narrative of origins.', effective_date: Date.current, status: 'active')
    @r1 = Rule.publish_new!(corpus_scope: 'Hebrew OT', rule_text: 'Translate literally; keep word order.', effective_date: Date.current, status: 'active')
    @r2 = Rule.publish_new!(corpus_scope: 'Hebrew OT', rule_text: 'Never smooth a difficult phrase.', effective_date: Date.current, status: 'active')
    @greek_rule = Rule.publish_new!(corpus_scope: 'Greek NT', rule_text: 'Greek NT only.', effective_date: Date.current, status: 'active')
    @wr = WorkflowRule.publish_new!(category: 'routing', applies_to: 'all', corpus_scope: 'all', rule_text: 'Judge decides; Manager routes.', effective_date: Date.current, status: 'active')

    @groups = GROUPS.to_h { |code, (name, role, scopes)| [code, BotGroup.create!(code: code, name: name, role: role, scopes: scopes)] }
    @bot = CONNECTIONS.to_h { |who, (code, name)| [who, GrokBotConnection.create!(name: name, bot_group: @groups.fetch(code))] }
  end

  # ---- helpers --------------------------------------------------------------------------------

  def say(text)
    puts "  #{text}" if ENV['SIM_VERBOSE']
  end

  def act(as, tool, args = {})
    data = mcp_data(@bot.fetch(as), tool, args)
    say "#{as.ljust(16)} #{tool}(#{args.except(:output_text, :verse_text).values_at(:translation_run_id, :status, :output_type, :round_number).compact.join(' ')})"
    data
  end

  def refused(as, tool, args, pattern = nil)
    error, text = mcp(@bot.fetch(as), tool, args)
    assert error, "#{as} #{tool} #{args.inspect} should have been refused"
    assert_match pattern, text.to_s, "#{as} #{tool}" if pattern
    say "#{as.ljust(16)} #{tool} REFUSED: #{text.to_s[0, 70]}"
    text
  end

  # What the app does: it, not a bot, moves a run through its statuses and rounds.
  def app_moves(run, status)
    res = run.reload.advance!(status)
    say "app              advance!(#{run.translation_run_id} -> #{status})"
    res
  end

  # The app layer's token bookkeeping; bots read the counts but cannot report them.
  def app_tokens(run, bot, input_tokens, output_tokens)
    run.reload.add_tokens!(bot, input_tokens: input_tokens, output_tokens: output_tokens)
  end

  # The Manager records the outcome of a run the Judge has ruled on.
  def outcome(run, status)
    act('Manager', 'update_translation_run', { translation_run_id: run.translation_run_id, status: status })
  end

  def write(as, run, round, type, text, **extra)
    act(as, 'record_decision', { translation_run_id: run.translation_run_id, round_number: round, output_type: type, output_text: text }.merge(extra))
  end

  def trail(as, run)
    act(as, 'list_decisions', { translation_run_id: run.translation_run_id })['decisions']
  end

  def new_run(verse, **attrs)
    make_run(**{ text_content: @verses.fetch(verse), assigned_bots: ALL_FIVE_AND_MANAGER }.merge(attrs))
  end

  def final_verse(verse)
    TextContent.unscoped.find(@verses.fetch(verse).id).lsv_literal_reconstruction
  end

  # ---- the day --------------------------------------------------------------------------------

  test 'a full LSV day: four runs, teams of bots, hostile attempts, then every invariant still holds' do
    say 'Admins have published the brief, the rules and the workflow rule.'
    preflight
    run1 = happy_path
    run2 = rework_round
    run3 = escalation(run1)
    run4 = challenge_replaces_verse(run1)
    hostile_attempts
    teams_inherit_their_group
    end_of_day_invariants(run1, run2, run3, run4)
  end

  # Every bot sees exactly the tools its job needs, no more.
  def preflight
    say '--- preflight: each bot lists its tools'
    reads = %w[get_book_brief get_corpus_sources get_rule get_translation_run get_verses get_workflow_rule list_rules
               list_translation_runs list_workflow_rules get_decision list_decisions]
    {
      'Lexicon' => reads + %w[record_decision],
      'Book Owner' => reads + %w[record_decision],
      'Translator' => reads + %w[record_decision],
      'Translator #2' => reads + %w[record_decision],
      'Rules Checker' => reads + %w[record_decision],
      'Rules Checker #2' => reads + %w[record_decision],
      'Judge' => reads + %w[record_decision],
      'Manager' => reads + %w[update_translation_run write_final_verse]
    }.each do |bot, expected|
      listed = tool_names(@bot.fetch(bot))
      assert_empty expected - listed, "#{bot} is missing tools"
      assert_empty listed.grep(/delete|destroy|create_translation|update_decision|edit/), "#{bot} must have no destructive tools"
    end
    # Translation Runs are read-only for bots; only the Manager has the two write tools
    @bot.each_key do |who|
      next if who == 'Manager'

      %w[update_translation_run write_final_verse].each { |t| refute_includes tool_names(@bot[who]), t, who }
    end
    assert_includes tool_names(@bot['Manager']), 'write_final_verse'
    refute_includes tool_names(@bot['Manager']), 'record_decision', 'the Manager does not write the Decision Trail'
    # the team members share their group's permissions and role
    assert_equal tool_names(@bot['Translator']).sort, tool_names(@bot['Translator #2']).sort
    assert_equal %w[Translator Translator], [@bot['Translator'].acting_as, @bot['Translator #2'].acting_as]
  end

  # TR-001: the straight line from queued to the final verse.
  def happy_path
    say '--- TR-001: happy path'
    run = new_run('1')
    assert_equal ['TR-001', 'queued', 1], run.values_at(:translation_run_id, :status, :current_round)

    app_moves(run, 'in_progress')
    app_tokens(run, 'Manager', 40, 5)
    assert_equal 'in_progress', act('Manager', 'get_translation_run', { translation_run_id: 'TR-001' }).dig('translation_run', 'status')

    # Lexicon: reads the brief, the Hebrew rules (and only those), and the verse; records its word file
    brief = act('Lexicon', 'get_book_brief', { book: 'GEN', corpus: 'Hebrew OT' })
    assert_equal ['BB-001', 1], brief['book_brief'].values_at('book_brief_id', 'version')
    rules = act('Lexicon', 'list_rules', { corpus: 'Hebrew OT' })
    assert_equal [@r1.rule_id, @r2.rule_id].sort, JSON.parse(rules.to_json).dig('rules').map { |r| r['rule_id'] }.sort
    refute_includes rules.to_json, @greek_rule.rule_id, 'rules never cross corpora'
    verse = act('Lexicon', 'get_verses', { source: 'MT_WLC', book: 'GEN', chapter: 1, verse_from: 1 })
    assert_includes verse.to_json, SOURCE_TEXT['1'], 'source text is served exactly as stored'
    written = write('Lexicon', run, 1, 'word_file', 'ראשית: beginning; ברא: create.', client_request_id: 'lex-1')
    assert_equal ['Lexicon', 'LX - Lexicon Team #1'], written['decision'].values_at('bot_name', 'recorded_by')
    write('Book Owner', run, 1, 'context_note', 'Opening of the Torah; heading of the whole book.', client_request_id: 'bo-1')

    # Translator: reads what the others recorded, writes a draft; a lost reply makes it retry
    seen = trail('Translator', run)
    assert_equal [['Lexicon', 'word_file'], ['Book Owner', 'context_note']], seen.map { |d| d.values_at('bot_name', 'output_type') }
    draft = write('Translator', run, 1, 'draft', 'In beginning created God', client_request_id: 'tr-1', confidence: 'medium', rule_ids_cited: [@r1.rule_id])
    assert_equal false, draft['already_recorded']
    retry_ = write('Translator', run, 1, 'draft', 'In beginning created God', client_request_id: 'tr-1', confidence: 'medium', rule_ids_cited: [@r1.rule_id])
    assert_equal [true, draft['decision']['decision_id']], [retry_['already_recorded'], retry_['decision']['decision_id']]
    app_moves(run, 'rules_review')
    app_tokens(run, 'Translator', 900, 140)

    # Rules Checker: reviews (reading everything the others wrote), cites rules
    assert_equal 3, trail('Rules Checker', run).size
    write('Rules Checker', run, 1, 'review', 'Complies with R-HEB-001 and R-HEB-002.', rule_ids_cited: [@r1.rule_id, @r2.rule_id], confidence: 'high')
    app_moves(run, 'judge_review')
    app_tokens(run, 'Rules Checker', 600, 80)

    # Meanwhile an admin publishes a new brief version: the Judge sees it at once (nothing is cached)
    @brief.publish_version!(brief_text: 'Genesis: narrative of origins (revised).', effective_date: Date.current, status: 'active')
    judge_brief = act('Judge', 'get_book_brief', { book_brief_id: 'BB-001' })
    assert_equal [2, 'Genesis: narrative of origins (revised).'], judge_brief['book_brief'].values_at('version', 'brief_text')

    # Judge: reads everyone's work in workflow order and rules. It has no way to change the run itself.
    full = trail('Judge', run)
    assert_equal ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker'], full.map { |d| d['bot_name'] }
    refused('Manager', 'update_translation_run', { translation_run_id: 'TR-001', status: 'approved' }, /has not recorded a ruling/)
    write('Judge', run, 1, 'ruling', 'Approved: literal and within the rules.', confidence: 'high')
    refused('Judge', 'update_translation_run', { translation_run_id: 'TR-001', status: 'approved' })
    app_tokens(run, 'Judge', 300, 40)
    assert_equal 'judge_review', run.reload.status

    # Manager: records the outcome (its one field on a run), then is the one writer of the final verse
    approved = outcome(run, 'approved')
    assert_equal ['approved', false], [approved.dig('translation_run', 'status'), approved['already_recorded']]
    assert_equal true, outcome(run, 'approved')['already_recorded'], 'a retry is harmless'
    assert_nil final_verse('1'), 'nothing is written to Text Contents until the Manager does it'
    written = act('Manager', 'write_final_verse', { translation_run_id: 'TR-001', verse_text: FINAL['1'] })
    assert_equal [true, false, nil], written.values_at('written', 'previous_value_saved', 'revision_id')
    assert_equal FINAL['1'], final_verse('1')
    assert_equal SOURCE_TEXT['1'], @verses['1'].reload.content
    assert_equal 0, TextContentRevision.count

    run.reload
    assert_equal ['approved', 1], run.values_at(:status, :current_round)
    refute_nil run.started_at
    refute_nil run.completed_at
    assert_equal({ 'Manager' => 40, 'Translator' => 900, 'Rules Checker' => 600, 'Judge' => 300 }, run.token_counts.transform_values { |c| c['input_tokens'] })
    run
  end

  # TR-002: the Rules Checker rejects the first draft; round 2 passes (team #2 does round 2).
  def rework_round
    say '--- TR-002: one rework round'
    run = new_run('2')
    app_moves(run, 'in_progress')
    write('Translator', run, 1, 'draft', 'And the earth was a wasteland')
    app_moves(run, 'rules_review')
    write('Rules Checker', run, 1, 'review', 'Fails R-HEB-002: "wasteland" smooths the Hebrew.', rule_ids_cited: [@r2.rule_id], confidence: 'high')
    back = app_moves(run, 'in_progress')
    assert_equal 2, back[:current_round], 'sending it back starts round 2'
    assert_equal 2, act('Judge', 'get_translation_run', { translation_run_id: 'TR-002' }).dig('translation_run', 'current_round')
    refused('Translator', 'record_decision', { translation_run_id: 'TR-002', round_number: 3, output_type: 'draft', output_text: 'x' })

    # a different bot of the same team picks the work up; it reads the first round written by team #1
    assert_equal ['Translator', 'Rules Checker'], trail('Translator #2', run).map { |d| d['bot_name'] }
    second = write('Translator #2', run, 2, 'draft', FINAL['2'])
    assert_equal ['Translator', 'TR - Translator Team #2'], second['decision'].values_at('bot_name', 'recorded_by')
    app_moves(run, 'rules_review')
    write('Rules Checker #2', run, 2, 'review', 'Complies.', rule_ids_cited: [@r1.rule_id, @r2.rule_id])
    app_moves(run, 'judge_review')
    write('Judge', run, 2, 'ruling', 'Approved in round 2.')
    outcome(run, 'approved')
    act('Manager', 'write_final_verse', { translation_run_id: 'TR-002', verse_text: FINAL['2'] })

    ordered = trail('Judge', run).map { |d| d.values_at('round_number', 'bot_name') }
    assert_equal [[1, 'Translator'], [1, 'Rules Checker'], [2, 'Translator'], [2, 'Rules Checker'], [2, 'Judge']], ordered, 'ordered by round, then bot'
    assert_equal FINAL['2'], final_verse('2')
    run.reload
  end

  # TR-003: two failed rounds escalate to Jeff; the run is then final for bots.
  def escalation(run1)
    say '--- TR-003: two failed rounds, escalated'
    run = new_run('3', assigned_bots: WORKERS)
    app_moves(run, 'in_progress')
    write('Translator', run, 1, 'draft', 'And said God light be')
    app_moves(run, 'rules_review')
    app_moves(run, 'in_progress')
    write('Translator #2', run, 2, 'draft', 'And said God light shall be')
    app_moves(run, 'rules_review')
    app_moves(run, 'judge_review')
    judged = app_moves(run, 'in_progress')
    assert_equal ['escalated', true], [judged[:status], judged[:auto_escalated]], 'a third round escalates to Jeff'
    write('Judge', run, 2, 'escalation', 'Two rounds failed on R-HEB-001; packaged for Jeff.')

    refused('Manager', 'update_translation_run', { translation_run_id: 'TR-003', status: 'approved' }, /judge_review/)
    refused('Manager', 'update_translation_run', { translation_run_id: 'TR-003', status: 'in_progress' })
    refused('Judge', 'record_decision', { translation_run_id: 'TR-003', round_number: 2, output_type: 'draft', output_text: 'late' }, /decisions can only be recorded/)
    refused('Manager', 'write_final_verse', { translation_run_id: 'TR-003', verse_text: 'x' }, /Judge has approved/)
    assert_nil final_verse('3')

    # Jeff: bots work together, so every bot reads every run, assigned to it or not (TR-003 was not given to Lexicon)
    assert_equal 3, act('Lexicon', 'list_decisions', { translation_run_id: 'TR-003' })['total']
    assert_equal 3, act('Book Owner', 'list_decisions', { translation_run_id: 'TR-003' })['total']
    assert_equal 3, act('Manager', 'list_decisions', { translation_run_id: 'TR-003' })['total']
    assert_equal 'escalated', run.reload.status
    assert_equal 'approved', run1.reload.status
    run
  end

  # TR-004: a challenge is a NEW row; approving it replaces the verse and keeps the old one as history.
  def challenge_replaces_verse(run1)
    say '--- TR-004: challenge of TR-001'
    run = make_run(text_content: @verses['1'], run_type: 'challenge', parent_run: run1, assigned_bots: WORKERS)
    assert_equal [run1, 'challenge', 'queued'], [run.parent_run, run.run_type, run.status]
    refused('Manager', 'update_translation_run', { translation_run_id: 'TR-004', status: 'approved', parent_run_id: 'TR-002' })
    assert_equal run1, run.reload.parent_run, 'bots cannot re-parent a run'

    app_moves(run, 'in_progress')
    write('Translator', run, 1, 'draft', 'In the beginning created God')
    app_moves(run, 'rules_review')
    write('Rules Checker', run, 1, 'review', 'Complies.', rule_ids_cited: [@r1.rule_id])
    app_moves(run, 'judge_review')
    write('Judge', run, 1, 'ruling', 'Challenge upheld: add the article.')
    outcome(run, 'approved')
    replaced = act('Manager', 'write_final_verse', { translation_run_id: 'TR-004', verse_text: 'In the beginning created God' })
    assert_equal [true, true], replaced.values_at('written', 'previous_value_saved')

    assert_equal 'In the beginning created God', final_verse('1'), 'Text Contents holds only the current approved verse'
    revision = TextContentRevision.sole
    assert_equal [@verses['1'].id, FINAL['1'], run.id], [revision.text_content_id, revision.previous_value, revision.translation_run_id]
    assert_equal 'approved', run1.reload.status, 'the disputed run is not touched'
    run.reload
  end

  # TR-005: every forbidden move is refused, and none of them changes anything.
  def hostile_attempts
    say '--- TR-005: hostile attempts'
    run = new_run('1', assigned_bots: ALL_FIVE_AND_MANAGER, status: 'judge_review', current_round: 1)
    before = state_fingerprint

    # no bot but the Manager has a write tool on runs, and the Manager's is just the outcome
    (@bot.keys - ['Manager']).each do |who|
      refused(who, 'update_translation_run', { translation_run_id: run.translation_run_id, status: 'approved' })
      refused(who, 'update_translation_run', { translation_run_id: run.translation_run_id, input_tokens: 5, token_bot: 'Judge' })
      refused(who, 'write_final_verse', { translation_run_id: run.translation_run_id, verse_text: 'x' })
    end
    refused('Manager', 'update_translation_run', { translation_run_id: run.translation_run_id, status: 'approved' }, /has not recorded a ruling/)
    refused('Manager', 'update_translation_run', { translation_run_id: run.translation_run_id, status: 'queued' })
    refused('Manager', 'update_translation_run', { translation_run_id: run.translation_run_id, status: 'escalated' })
    refused('Manager', 'update_translation_run', { translation_run_id: run.translation_run_id, status: 'approved', current_round: 1, notes: 'x', assigned_bots: ['Judge'] })
    refused('Manager', 'update_translation_run', { translation_run_id: run.translation_run_id, status: 'approved', input_tokens: 5, token_bot: 'Judge' })
    refused('Manager', 'write_final_verse', { translation_run_id: run.translation_run_id, verse_text: 'too early' }, /Judge has approved/)
    refused('Judge', 'record_decision', { translation_run_id: run.translation_run_id, round_number: 1, output_type: 'ruling', output_text: 'x', bot_name: 'Translator' })
    refused('Judge', 'record_decision', { translation_run_id: run.translation_run_id, round_number: 1, output_type: 'ruling', output_text: 'x', recorded_by: 'MG - Manager' })
    refused('Manager', 'record_decision', { translation_run_id: run.translation_run_id, round_number: 1, output_type: 'draft', output_text: 'x' })
    refused('Judge', 'record_decision', { translation_run_id: run.translation_run_id, round_number: 1, output_type: 'ruling', output_text: 'a' * 200_001 })
    refused('Judge', 'record_decision', { translation_run_id: run.translation_run_id, round_number: 1, output_type: 'ruling', output_text: 'x', rule_ids_cited: ['R-HEB-999'] }, /do not exist/)
    refused('Judge', 'record_decision', { translation_run_id: run.translation_run_id, round_number: 1, output_type: 'ruling', output_text: '   ' })
    refused('Lexicon', 'update_decision', { decision_id: 'DT-001', output_text: 'tampered' })
    refused('Judge', 'delete_decision', { decision_id: 'DT-001' })
    refused('Judge', 'create_translation_run', { corpus: 'Hebrew OT' })

    assert_equal before, state_fingerprint, 'nothing a hostile bot tried changed any data'

    # unknown, wrong and disabled tokens never get in
    post '/mcp', params: { jsonrpc: '2.0', id: 1, method: 'tools/list' }.to_json,
                 headers: { 'Content-Type' => 'application/json', 'Accept' => 'application/json, text/event-stream', 'Authorization' => 'Bearer lsv_nope' }
    assert_response :unauthorized
    @bot['Translator'].update!(enabled: false)
    rpc(@bot['Translator'], 'tools/list')
    assert_response :unauthorized
    @bot['Translator'].update!(enabled: true)
    assert_equal before, state_fingerprint
  end

  # TR-006: teams. A new member of a group inherits it; changing the group changes every member at once.
  def teams_inherit_their_group
    say '--- TR-006: teams inherit their group'
    newcomer = GrokBotConnection.create!(name: 'TR - Translator Team #3', bot_group: @groups['TR'])
    @bot['Translator #3'] = newcomer
    assert_equal tool_names(@bot['Translator']).sort, tool_names(newcomer).sort
    assert_equal 'Translator', newcomer.acting_as
    run = new_run('3', assigned_bots: WORKERS, status: 'in_progress', current_round: 2)
    wrote = write('Translator #3', run, 2, 'draft', 'A late draft by the new team member.')
    assert_equal ['Translator', 'TR - Translator Team #3'], wrote['decision'].values_at('bot_name', 'recorded_by')

    # the group loses its read of governance: every member loses it on the very next request
    group = @groups['TR']
    group.update!(scopes: group.scopes - %w[governance])
    ['Translator', 'Translator #2', 'Translator #3'].each do |who|
      refute_includes tool_names(@bot.fetch(who)), 'list_rules', who
      refused(who, 'list_rules', { corpus: 'Hebrew OT' })
    end
    assert_includes tool_names(@bot['Rules Checker']), 'list_rules', 'other groups are untouched'
    group.update!(scopes: group.scopes + %w[governance])
    ['Translator', 'Translator #2', 'Translator #3'].each { |who| assert_includes tool_names(@bot.fetch(who)), 'list_rules', who }

    # a group that holds a Manager-only scope must be the Manager's
    bad = BotGroup.new(code: 'XX', name: 'Bad', role: 'Judge', scopes: %w[verse_write])
    refute bad.valid?
    # a group with members cannot be deleted, so no token is ever orphaned
    refute group.destroy
    assert_equal 3, group.reload.grok_bot_connections.count
    run.update!(status: 'rejected')
  end

  def state_fingerprint
    {
      decisions: DecisionTrail.order(:id).pluck(:decision_id, :bot_name, :recorded_by, :round_number, :output_text, :client_request_id),
      runs: TranslationRun.order(:id).pluck(:translation_run_id, :status, :current_round, :token_counts, :parent_run_id),
      verses: TextContent.unscoped.order(:id).pluck(:id, :lsv_literal_reconstruction),
      revisions: TextContentRevision.order(:id).pluck(:previous_value, :translation_run_id)
    }
  end

  # After everything above, the client's rules still hold across the whole database.
  def end_of_day_invariants(run1, run2, run3, run4)
    say '--- end of day: invariants'
    # one table, correct author on every row, ids sequential, nothing edited
    rows = DecisionTrail.order(:id)
    assert_equal rows.map(&:decision_id), (1..rows.size).map { |i| format('DT-%03d', i) }
    rows.each do |row|
      writer = GrokBotConnection.find_by!(name: row.recorded_by)
      assert_equal row.bot_name, writer.acting_as, "#{row.decision_id}: the role on the row is the writer's role"
      assert writer.scope?('decision_trail_write'), "#{row.decision_id} was written by #{row.recorded_by}"
      assert writer.tool_calls.where(tool_name: 'record_decision').exists?, "#{row.recorded_by} has an audit record for its writes"
    end
    assert_empty rows.pluck(:bot_name) - DecisionTrail::BOTS, 'the Manager never writes the trail'
    assert_equal({ 'Lexicon' => 1, 'Book Owner' => 1, 'Translator' => 7, 'Rules Checker' => 4, 'Judge' => 4 }, DecisionTrail.group(:bot_name).count)
    assert_equal({ 'TR - Translator Team #1' => 4, 'TR - Translator Team #2' => 2, 'TR - Translator Team #3' => 1,
                   'RL - Rules Team #1' => 3, 'RL - Rules Team #2' => 1, 'LX - Lexicon Team #1' => 1,
                   'BO - Book Owner Team #1' => 1, 'JD - Judge Team #1' => 4 }, DecisionTrail.group(:recorded_by).count,
                 'which bot of a team wrote what')

    # final run states
    assert_equal %w[approved approved escalated approved], [run1, run2, run3, run4].map { |r| r.reload.status }
    listed = act('Manager', 'list_translation_runs', { status: 'approved' })
    assert_equal 3, listed['total'] || listed['count']
    assert_equal %w[TR-004], act('Manager', 'list_translation_runs', { parent_run_id: 'TR-001' })['translation_runs'].map { |r| r['translation_run_id'] }

    # the verse lives in exactly one place; Operations tables carry none of it
    everything = FINAL.values + ['In the beginning created God']
    operations = [TranslationRun.all.map(&:attributes), GrokBotToolCall.all.map(&:attributes)].to_json
    everything.each { |text| refute_includes operations, text, "verse text must not be stored in Operations: #{text}" }
    SOURCE_TEXT.each_value { |text| refute_includes operations, text, 'source text is not copied into Operations either' }
    assert_equal SOURCE_TEXT, @verses.to_h { |v, tc| [v, tc.reload.content] }, 'source text is never touched'
    assert_equal({ '1' => 'In the beginning created God', '2' => FINAL['2'], '3' => nil }, @verses.to_h { |v, _| [v, final_verse(v)] })

    # the history keeps the verse that was replaced
    assert_equal [FINAL['1']], TextContentRevision.pluck(:previous_value)

    # append-only holds at the database, whatever the application does
    assert_db_rejects { DecisionTrail.connection.execute("UPDATE decision_trails SET output_text = 'x'") }
    assert_db_rejects { DecisionTrail.connection.execute('DELETE FROM decision_trails') }
    assert_db_rejects { TextContentRevision.connection.execute('DELETE FROM text_content_revisions') }
    assert_db_rejects { TranslationRun.connection.execute('DELETE FROM translation_runs') }
    assert_db_rejects { BookBrief.connection.execute('DELETE FROM book_briefs') }

    # versions: both brief versions kept, only the newest is active
    assert_equal [[1, false], [2, true]], BookBrief.where(book_brief_id: 'BB-001').order(:version).pluck(:version, :active)

    # every call is in the audit log, and errors are logged as errors
    log = GrokBotToolCall.all
    assert_operator log.where(status: 'ok').count, :>, 50
    assert_operator log.where(status: 'error').count, :>=, 5
    assert_equal 0, log.where(tool_name: 'write_final_verse').where("arguments::text LIKE '%created%'").count, 'verse text is kept out of the audit log'
  end
end
