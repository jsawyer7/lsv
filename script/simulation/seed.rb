# Seeds a THROWAWAY database for the live simulation (run by script/simulation/run.sh via `rails runner`).
# Never point this at a real database: runs, decisions and revisions are append-only and cannot be cleaned up.
abort 'Refusing to seed: set SIM_DIR (use script/simulation/run.sh).' unless ENV['SIM_DIR']
abort "Refusing to seed #{ActiveRecord::Base.connection.current_database}: only *_sim databases." unless ActiveRecord::Base.connection.current_database.end_with?('_sim')

require 'json'
BOTS = ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge', 'Manager'].freeze
READS = %w[scripture governance book_briefs decision_trail translation_runs].freeze
# Permissions live in the bot GROUP (code => name, role, scopes); each bot of a team is its own connection with its own token.
GROUPS = {
  'LX' => ['Lexicon Bots', 'Lexicon', READS + %w[decision_trail_write]],
  'BO' => ['Book Owner Bots', 'Book Owner', READS + %w[decision_trail_write]],
  'TR' => ['Translator Bots', 'Translator', READS + %w[decision_trail_write]],
  'RL' => ['Rules Bots', 'Rules Checker', READS + %w[decision_trail_write]],
  'JD' => ['Judge Bots', 'Judge', READS + %w[decision_trail_write]],
  'MG' => ['Manager Bots', 'Manager', READS + %w[translation_runs_write verse_write]]
}.freeze
# who (the key the driver uses) => [group, connection name]
CONNECTIONS = {
  'Lexicon' => ['LX', 'LX - Lexicon Team #1'], 'Book Owner' => ['BO', 'BO - Book Owner Team #1'],
  'Translator' => ['TR', 'TR - Translator Team #1'], 'Translator #2' => ['TR', 'TR - Translator Team #2'],
  'Rules Checker' => ['RL', 'RL - Rules Team #1'], 'Rules Checker #2' => ['RL', 'RL - Rules Team #2'],
  'Judge' => ['JD', 'JD - Judge Team #1'], 'Manager' => ['MG', 'MG - Manager']
}.freeze

lang = Language.unscoped.find_or_create_by!(code: 'hbo') { |l| l.name = 'Hebrew' }
source = Source.unscoped.find_or_create_by!(code: 'MT_WLC') { |s| s.name = 'WLC'; s.language = lang }
book = Book.unscoped.find_or_create_by!(code: 'GEN') { |b| b.std_name = 'Genesis' }
unit_type = TextUnitType.unscoped.find_or_create_by!(code: 'BIB_VERSE') { |t| t.name = 'Verse' }
CorpusSource.publish_new!(corpus: 'Hebrew OT', source: source, effective_date: Date.current, status: 'active')
BookBrief.publish_new!(book: book, corpus: 'Hebrew OT', brief_text: 'Genesis: narrative of origins.', effective_date: Date.current, status: 'active')
Rule.publish_new!(corpus_scope: 'Hebrew OT', rule_text: 'Translate literally.', effective_date: Date.current, status: 'active')
WorkflowRule.publish_new!(category: 'routing', applies_to: 'all', corpus_scope: 'all', rule_text: 'Judge decides; Manager routes.', effective_date: Date.current, status: 'active')

verse = lambda do |n|
  TextContent.unscoped.create!(source: source, book: book, unit_key: "MT_WLC|GEN|1|#{n}", text_unit_type: unit_type, language: lang,
                               unit_group: 1, unit: n.to_s, content: "מקור #{n} #{'א' * n}")
end
run = lambda do |n, status: 'queued', assigned: BOTS|
  TranslationRun.create!(corpus: 'Hebrew OT', source: source, text_content: verse.call(n), status: status, assigned_bots: assigned)
end

pipeline = (1..6).map { |n| run.call(n).translation_run_id }
judged = run.call(11, status: 'judge_review')
DecisionTrail.create!(translation_run: judged, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'Seeded ruling: ready for the Manager.')
meta = {
  'pipeline' => pipeline,                                                   # six runs, each walked through the full pipeline in parallel
  'dedupe_run' => run.call(7, status: 'in_progress').translation_run_id,    # 10 identical retries at once
  'team_run' => run.call(8, status: 'in_progress', assigned: ['Translator']).translation_run_id, # two teammates write at once; not assigned to most bots
  'unruled_run' => run.call(9, status: 'judge_review').translation_run_id,  # the Judge has NOT ruled: the Manager must be refused
  'outcome_run' => judged.translation_run_id,                               # 10 Managers race to approve (5) or reject (5) it
  'verse_run' => run.call(10, status: 'approved').translation_run_id        # Manager writes 5 different verses at once
}
meta['verse_run_text_content_id'] = TranslationRun.find_by!(translation_run_id: meta['verse_run']).text_content_id

groups = GROUPS.to_h { |code, (name, role, scopes)| [code, BotGroup.create!(code: code, name: name, role: role, scopes: scopes)] }
tokens = CONNECTIONS.to_h do |who, (code, name)|
  [who, GrokBotConnection.create!(name: name, bot_group: groups.fetch(code)).plain_token]
end
File.write(File.join(ENV['SIM_DIR'], 'tokens.json'), JSON.pretty_generate(tokens))
File.write(File.join(ENV['SIM_DIR'], 'meta.json'), JSON.pretty_generate(meta))
puts "seeded #{TranslationRun.count} runs, #{BotGroup.count} bot groups, #{GrokBotConnection.count} bot connections in #{ActiveRecord::Base.connection.current_database}"
