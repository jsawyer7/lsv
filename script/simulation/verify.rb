# After the live run: checks what is actually IN the database (run via `rails runner`, only on *_sim databases).
abort 'only *_sim databases' unless ActiveRecord::Base.connection.current_database.end_with?('_sim')
require 'json'
require Rails.root.join('lib/append_only_table')
DIR = ENV.fetch('SIM_DIR')
meta = JSON.parse(File.read(File.join(DIR, 'meta.json')))
texts = JSON.parse(File.read(File.join(DIR, 'verse_race.json')))
results = []
check = lambda do |name, passed|
  passed = passed ? true : false
  results << passed
  puts "#{passed ? 'PASS' : 'FAIL'}  #{name}"
end

trails = DecisionTrail.all
check.call('no duplicate (run, bot, round, client_request_id) rows exist', trails.where.not(client_request_id: nil).group(:translation_run_id, :bot_name, :round_number, :client_request_id).having('count(*) > 1').count.empty?)
ids = trails.order(:id).pluck(:decision_id)
nums = ids.map { |d| d[/\d+/].to_i }
check.call('decision ids are unique, ascending and DT-formatted; a gap only comes from a lost retry race (at most 9 per race, 2 races)',
           nums == nums.sort && nums.uniq.size == nums.size && ids.all? { |d| d.match?(DecisionTrail::ID_FORMAT) } && (nums.max - nums.size) <= 18)
expected_rows = meta['pipeline'].size * 5 + 2 + 10 + 1
check.call("exactly #{expected_rows} Decision Trail rows (5 per pipeline run + 2 from the retry races + 10 from the team race + 1 seeded ruling)", trails.count == expected_rows)
check.call('every row was written by the bot that owns its type', trails.pluck(:bot_name, :output_type).uniq.sort == [['Book Owner', 'context_note'], ['Judge', 'ruling'], ['Lexicon', 'word_file'], ['Rules Checker', 'review'], ['Translator', 'draft']])

# who wrote what: recorded_by is a real connection of the same role; only the seeded ruling has none
written_by_bots = trails.where.not(recorded_by: nil)
check.call('every row written over MCP names a real connection whose role is the row\'s bot_name; only the 1 seeded row has none',
           trails.where(recorded_by: nil).count == 1 &&
             written_by_bots.all? { |d| GrokBotConnection.find_by(name: d.recorded_by)&.acting_as == d.bot_name })
pipeline_ids = TranslationRun.where(translation_run_id: meta['pipeline']).pluck(:id)
check.call('in the pipelines the two Translators and the two Rules Checkers took turns (3 runs each)',
           trails.where(translation_run_id: pipeline_ids, bot_name: 'Translator').group(:recorded_by).count == { 'TR - Translator Team #1' => 3, 'TR - Translator Team #2' => 3 } &&
             trails.where(translation_run_id: pipeline_ids, bot_name: 'Rules Checker').group(:recorded_by).count == { 'RL - Rules Team #1' => 3, 'RL - Rules Team #2' => 3 })
check.call('the team race wrote 5 rows per teammate under the same role', trails.where(translation_run: TranslationRun.find_by!(translation_run_id: meta['team_run'])).group(:recorded_by).count == { 'TR - Translator Team #1' => 5, 'TR - Translator Team #2' => 5 })

runs = TranslationRun.where(translation_run_id: meta['pipeline'])
check.call('all pipeline runs are approved, round 1, with start and completion times', runs.all? { |r| r.status == 'approved' && r.current_round == 1 && r.started_at && r.completed_at })
check.call('bots cannot report tokens: every run still has empty token counts', TranslationRun.all.all? { |r| r.token_counts == {} })

outcome = TranslationRun.find_by!(translation_run_id: meta['outcome_run'])
check.call('the Manager race left ONE final outcome (approved or rejected) with a completion time', %w[approved rejected].include?(outcome.status) && outcome.completed_at)
check.call('the run the Judge had not ruled on is untouched', TranslationRun.find_by!(translation_run_id: meta['unruled_run']).values_at(:status, :completed_at) == ['judge_review', nil])

check.call('every pipeline verse holds exactly its own final verse, and the source text is untouched',
           runs.all? { |r| tc = TextContent.unscoped.find(r.text_content_id); tc.lsv_literal_reconstruction == "final verse of #{r.translation_run_id}" && tc.content.start_with?('מקור') })

tc_id = meta['verse_run_text_content_id']
current = TextContent.unscoped.find(tc_id).lsv_literal_reconstruction
history = TextContentRevision.where(text_content_id: tc_id).order(:id).pluck(:previous_value)
check.call('the verse race kept ALL 5 verses: 1 current + 4 in history, none lost, none duplicated', ([current] + history).sort == texts.sort && history.uniq.size == history.size)
check.call('history rows name the run that replaced them', TextContentRevision.where(text_content_id: tc_id).pluck(:translation_run_id).uniq == [TranslationRun.find_by!(translation_run_id: meta['verse_run']).id])
check.call('pipeline verses (written once) have no history', TextContentRevision.where.not(text_content_id: tc_id).count.zero?)

operations = [TranslationRun.all.map(&:attributes), GrokBotToolCall.all.map(&:attributes)].to_json
check.call('no final verse and no source text appears in Operations tables or the audit log', texts.none? { |t| operations.include?(t) } && operations.exclude?('final verse of TR') && operations.exclude?('מקור'))
check.call('every bot connection was used and is audited, each in its group', GrokBotConnection.all.all? { |c| c.tool_calls.exists? && c.bot_group && c.scopes == [] && c.bot_name.nil? })
check.call('6 bot groups exist; all 8 connections inherit them (no scopes of their own)', BotGroup.count == 6 && GrokBotConnection.count == 8 && GrokBotConnection.where(bot_group_id: nil).count.zero?)
check.call('append-only triggers are installed on the Decision Trail and the revisions table', %w[decision_trails text_content_revisions].all? { |t| AppendOnlyTable.installed?(t) })
begin
  ActiveRecord::Base.connection.execute("UPDATE decision_trails SET output_text = 'x'")
  check.call('the database refuses to edit the Decision Trail', false)
rescue ActiveRecord::StatementInvalid
  check.call('the database refuses to edit the Decision Trail', true)
end

puts "\n#{results.count(true)}/#{results.size} database checks passed"
exit(results.all? ? 0 : 1)
