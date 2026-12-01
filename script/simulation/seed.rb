# Seeds a THROWAWAY database for the live simulation (run by script/simulation/run.sh via `rails runner`).
# Never point this at a real database: runs, decisions and revisions are append-only and cannot be cleaned up.
abort 'Refusing to seed: set SIM_DIR (use script/simulation/run.sh).' unless ENV['SIM_DIR']
abort "Refusing to seed #{ActiveRecord::Base.connection.current_database}: only *_sim databases." unless ActiveRecord::Base.connection.current_database.end_with?('_sim')

require 'json'
BOTS = ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge', 'Manager'].freeze
SCOPES = {
  'Lexicon' => %w[scripture governance book_briefs decision_trail decision_trail_write translation_runs],
  'Book Owner' => %w[scripture governance book_briefs decision_trail decision_trail_write translation_runs],
  'Translator' => %w[scripture governance book_briefs decision_trail decision_trail_write translation_runs translation_runs_write],
  'Rules Checker' => %w[scripture governance book_briefs decision_trail decision_trail_write translation_runs translation_runs_write],
  'Judge' => %w[scripture governance book_briefs decision_trail decision_trail_write translation_runs translation_runs_write],
  'Manager' => %w[scripture governance book_briefs decision_trail translation_runs translation_runs_write verse_write]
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
run = lambda do |n, status: 'queued'|
  TranslationRun.create!(corpus: 'Hebrew OT', source: source, text_content: verse.call(n), status: status, assigned_bots: BOTS)
end

pipeline = (1..6).map { |n| run.call(n).translation_run_id }
meta = {
  'pipeline' => pipeline,                                   # six runs, each walked through the full pipeline in parallel
  'dedupe_run' => run.call(7, status: 'in_progress').translation_run_id,    # 10 identical retries at once
  'token_run' => run.call(8, status: 'in_progress').translation_run_id,     # 10 simultaneous token reports
  'start_run' => run.call(9).translation_run_id,                            # 10 bots race to start it
  'verse_run' => run.call(10, status: 'approved').translation_run_id        # Manager writes 5 different verses at once
}
meta['verse_run_text_content_id'] = TranslationRun.find_by!(translation_run_id: meta['verse_run']).text_content_id

tokens = BOTS.to_h do |name|
  [name, GrokBotConnection.create!(name: "#{name} (sim)", bot_name: name, scopes: SCOPES.fetch(name)).plain_token]
end
File.write(File.join(ENV['SIM_DIR'], 'tokens.json'), JSON.pretty_generate(tokens))
File.write(File.join(ENV['SIM_DIR'], 'meta.json'), JSON.pretty_generate(meta))
puts "seeded #{TranslationRun.count} runs, #{GrokBotConnection.count} bot connections in #{ActiveRecord::Base.connection.current_database}"
