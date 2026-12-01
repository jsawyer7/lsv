# After the live run: checks what is actually IN the database (run via `rails runner`, only on *_sim databases).
abort 'only *_sim databases' unless ActiveRecord::Base.connection.current_database.end_with?('_sim')
require 'json'
require Rails.root.join('lib/append_only_table')
DIR = ENV.fetch('SIM_DIR')
meta = JSON.parse(File.read(File.join(DIR, 'meta.json')))
texts = JSON.parse(File.read(File.join(DIR, 'verse_race.json')))
results = []
check = lambda do |name, passed|
  results << passed
  puts "#{passed ? 'PASS' : 'FAIL'}  #{name}"
end

trails = DecisionTrail.all
check.call('no duplicate (run, bot, round, client_request_id) rows exist', trails.where.not(client_request_id: nil).group(:translation_run_id, :bot_name, :round_number, :client_request_id).having('count(*) > 1').count.empty?)
ids = trails.order(:id).pluck(:decision_id)
nums = ids.map { |d| d[/\d+/].to_i }
check.call('decision ids are unique, ascending and DT-formatted; a gap only comes from a lost retry race (at most 9 = 10 racers - 1 winner)',
           nums == nums.sort && nums.uniq.size == nums.size && ids.all? { |d| d.match?(DecisionTrail::ID_FORMAT) } && (nums.max - nums.size) <= 9)
check.call("exactly #{meta['pipeline'].size * 5 + 1} Decision Trail rows (5 per pipeline run + 1 from the retry race)", trails.count == meta['pipeline'].size * 5 + 1)
check.call('every row was written by the bot that owns its type', trails.pluck(:bot_name, :output_type).uniq.sort == [['Book Owner', 'context_note'], ['Judge', 'ruling'], ['Lexicon', 'word_file'], ['Rules Checker', 'review'], ['Translator', 'draft']])

runs = TranslationRun.where(translation_run_id: meta['pipeline'])
check.call('all pipeline runs are approved, round 1, with start and completion times', runs.all? { |r| r.status == 'approved' && r.current_round == 1 && r.started_at && r.completed_at })
check.call('token totals per run are exact (Manager 10, Translator 100, Rules Checker 60, Judge 30 input tokens)',
           runs.all? { |r| r.token_counts.transform_values { |c| c['input_tokens'] } == { 'Manager' => 10, 'Translator' => 100, 'Rules Checker' => 60, 'Judge' => 30 } })
check.call('the token race run counted all 10 reports', TranslationRun.find_by!(translation_run_id: meta['token_run']).token_counts.dig('Translator', 'calls') == 10)

finals = runs.map { |r| TextContent.unscoped.find(r.text_content_id).lsv_literal_reconstruction }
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
check.call('the audit log recorded every bot connection that was used', GrokBotConnection.all.all? { |c| c.tool_calls.exists? })
check.call('append-only triggers are installed on the Decision Trail and the revisions table', %w[decision_trails text_content_revisions].all? { |t| AppendOnlyTable.installed?(t) })
begin
  ActiveRecord::Base.connection.execute("UPDATE decision_trails SET output_text = 'x'")
  check.call('the database refuses to edit the Decision Trail', false)
rescue ActiveRecord::StatementInvalid
  check.call('the database refuses to edit the Decision Trail', true)
end

puts "\n#{results.count(true)}/#{results.size} database checks passed"
exit(results.all? ? 0 : 1)
