# Plays the bots (teams, each bot with its own token) over REAL HTTP against a running server (plain Ruby, no Rails:
# it is a separate process, like Grok). Usage: ruby script/simulation/drive.rb http://127.0.0.1:3999 <sim dir>
#
# The APP LAYER is played by `app_move` (a SQL UPDATE through psql): bots cannot move a run through its statuses, so
# the driver does it the way the app or an admin would. Everything a bot does goes over HTTP.
require 'net/http'
require 'json'
require 'uri'

BASE = URI("#{ARGV.fetch(0)}/mcp")
DIR = ARGV.fetch(1)
TOKENS = JSON.parse(File.read(File.join(DIR, 'tokens.json')))
META = JSON.parse(File.read(File.join(DIR, 'meta.json')))
$results = []
$mutex = Mutex.new
$id = 0

def rpc(token, method, params = nil)
  req = Net::HTTP::Post.new(BASE)
  req['Content-Type'] = 'application/json'
  req['Accept'] = 'application/json, text/event-stream'
  req['MCP-Protocol-Version'] = '2025-06-18'
  req['Authorization'] = "Bearer #{token}" if token
  req.body = { jsonrpc: '2.0', id: $mutex.synchronize { $id += 1 }, method: method, params: params }.compact.to_json
  res = Net::HTTP.start(BASE.host, BASE.port, read_timeout: 60) { |http| http.request(req) }
  [res, (JSON.parse(res.body) rescue {})]
end

# => [is_error, data]
def call(bot, tool, args = {})
  res, body = rpc(TOKENS.fetch(bot), 'tools/call', { name: tool, arguments: args })
  return [true, body['error'] || "HTTP #{res.code}"] unless body['result']

  text = body['result']['content'].first['text']
  [body['result']['isError'] == true, (JSON.parse(text) rescue text)]
end

def ok!(bot, tool, args)
  error, data = call(bot, tool, args)
  raise "#{bot} #{tool} failed: #{data}" if error
  data
end

def check(name)
  passed =
    begin
      yield ? true : false
    rescue StandardError => e
      warn "   #{name}: #{e.class}: #{e.message}"
      false
    end
  $mutex.synchronize { $results << [name, passed] }
  puts "#{passed ? 'PASS' : 'FAIL'}  #{name}"
end

# The app layer: moves a run to a status (and stamps started_at), exactly what a bot is NOT allowed to do.
def app_move(id, status, round: nil)
  sets = ["status = '#{status}'", 'updated_at = now()']
  sets << 'started_at = COALESCE(started_at, now())' if status == 'in_progress'
  sets << "current_round = #{Integer(round)}" if round
  sql = "UPDATE translation_runs SET #{sets.join(', ')} WHERE translation_run_id = '#{id}'"
  raise "app_move failed: #{sql}" unless system('psql', ENV.fetch('DATABASE_URL'), '-q', '-v', 'ON_ERROR_STOP=1', '-c', sql, out: File::NULL)
end

def threads(count)
  Array.new(count) { |i| Thread.new { Thread.current.report_on_exception = false; yield i } }.map(&:value)
end

# --- 1. transport and security -----------------------------------------------------------------
check('every bot can initialize and list tools; replies are JSON, never cached, no ETag') do
  TOKENS.keys.all? do |bot|
    init, = rpc(TOKENS[bot], 'initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'sim', version: '1' } })
    list, body = rpc(TOKENS[bot], 'tools/list')
    [init, list].all? do |r|
      r.code == '200' && r['content-type'].to_s.include?('application/json') && r['cache-control'].to_s.include?('no-store') &&
        r['etag'].nil? && r['last-modified'].nil?
    end && body.dig('result', 'tools').any?
  end
end
check('only the Manager is offered the two run/verse write tools; every team member gets the same tools as its team') do
  names = TOKENS.keys.to_h { |b| [b, rpc(TOKENS[b], 'tools/list').last.dig('result', 'tools').map { |t| t['name'] }.sort] }
  manager_only = %w[write_final_verse update_translation_run]
  manager_only.all? { |t| names['Manager'].include?(t) } &&
    (names.keys - ['Manager']).none? { |b| (names[b] & manager_only).any? } &&
    names['Translator'] == names['Translator #2'] && names['Rules Checker'] == names['Rules Checker #2'] &&
    !names['Manager'].include?('record_decision')
end
check('missing, wrong and malformed tokens get 401 with no-store') do
  [nil, 'lsv_nope', 'Bearer'].all? { |t| r, = rpc(t, 'tools/list'); r.code == '401' && r['cache-control'].to_s.include?('no-store') }
end

# --- 2. six full pipelines in parallel (each walked by the bots, the app, and the Manager) ----------
check("#{META['pipeline'].size} verses go queued -> approved -> final verse, in parallel, with no cross-talk") do
  threads(META['pipeline'].size) do |i|
    id = META['pipeline'][i]
    translator = i.even? ? 'Translator' : 'Translator #2'          # both team members take turns
    checker = i.even? ? 'Rules Checker #2' : 'Rules Checker'
    app_move(id, 'in_progress')
    ok!('Lexicon', 'get_book_brief', { book: 'GEN', corpus: 'Hebrew OT' })
    ok!('Lexicon', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'word_file', output_text: "words #{id}", client_request_id: "lex-#{id}" })
    ok!('Book Owner', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'context_note', output_text: "context #{id}", client_request_id: "bo-#{id}" })
    seen = ok!(translator, 'list_decisions', { translation_run_id: id })['decisions']
    raise "#{translator} saw #{seen.size} rows" unless seen.map { |d| d['bot_name'] } == ['Lexicon', 'Book Owner']
    ok!(translator, 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'draft', output_text: "draft #{id}", client_request_id: "tr-#{id}", confidence: 'medium' })
    app_move(id, 'rules_review')
    ok!(checker, 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'review', output_text: "review #{id}", client_request_id: "rc-#{id}" })
    app_move(id, 'judge_review')
    ok!('Judge', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'ruling', output_text: "ruling #{id}", client_request_id: "j-#{id}" })
    out = ok!('Manager', 'update_translation_run', { translation_run_id: id, status: 'approved' })
    raise "#{id} not approved: #{out}" unless out['translation_run']['status'] == 'approved' && out['already_recorded'] == false
    ok!('Manager', 'write_final_verse', { translation_run_id: id, verse_text: "final verse of #{id}" })
    full = ok!('Judge', 'list_decisions', { translation_run_id: id })['decisions']
    raise "#{id} trail wrong: #{full.map { |d| d['bot_name'] }}" unless full.map { |d| d['bot_name'] } == ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge']
    raise "#{id} trail contains another run's rows" unless full.all? { |d| d['output_text'].end_with?(id) } && full.all? { |d| d['translation_run_id'] == id }
    raise "#{id} recorded_by wrong: #{full.map { |d| d['recorded_by'] }}" unless full.map { |d| d['recorded_by'] }[2, 2] == [translator == 'Translator' ? 'TR - Translator Team #1' : 'TR - Translator Team #2', checker == 'Rules Checker' ? 'RL - Rules Team #1' : 'RL - Rules Team #2']
  end
  META['pipeline'].all? { |id| ok!('Manager', 'get_translation_run', { translation_run_id: id })['translation_run']['status'] == 'approved' }
end

# --- 3. races ------------------------------------------------------------------------------------
check('10 identical retries sent at the same instant create exactly ONE Decision Trail row') do
  id = META['dedupe_run']
  replies = threads(10) { call('Translator', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'draft', output_text: 'one draft', client_request_id: 'same-id' }) }
  errors = replies.select(&:first).map(&:last)
  raise "#{errors.size} of 10 retries got an error: #{errors.uniq.first(3).inspect}" if errors.any?

  data = replies.map(&:last)
  ids = data.map { |d| d['decision']['decision_id'] }.uniq
  fresh = data.count { |d| d['already_recorded'] == false }
  raise "ids returned: #{ids.inspect}, fresh writes: #{fresh}" unless ids.size == 1 && fresh == 1

  true
end
check('the same id with different content is refused, never merged or duplicated') do
  error, text = call('Translator', 'record_decision', { translation_run_id: META['dedupe_run'], round_number: 1, output_type: 'draft', output_text: 'another draft', client_request_id: 'same-id' })
  error && text.to_s.include?('already used for a different output')
end
check('two teammates racing with the SAME client_request_id and DIFFERENT output: exactly one row is written') do
  id = META['dedupe_run']
  replies = threads(10) { |i| call(i.even? ? 'Translator' : 'Translator #2', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'draft', output_text: "teammate draft #{i}", client_request_id: 'clash-id' }) }
  wins = replies.reject(&:first)
  # a bot that wrote the same text twice may get a retry; two DIFFERENT texts can never both be stored under one id
  stored = ok!('Lexicon', 'list_decisions', { translation_run_id: id })['decisions'].select { |d| d['output_text'].start_with?('teammate draft') }
  stored.size == 1 && wins.map { |_, d| d['decision']['decision_id'] }.uniq.size == 1 && replies.count(&:first) == 9
end
check('10 writes from the two bots of a team at once, with unique ids: all stored, none lost, each under its own name') do
  id = META['team_run']
  replies = threads(10) { |i| call(i.even? ? 'Translator' : 'Translator #2', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'draft', output_text: "team draft #{i}", client_request_id: "team-#{i}" }) }
  raise "errors: #{replies.select(&:first).map(&:last).uniq.first(3)}" if replies.any?(&:first)

  rows = ok!('Lexicon', 'list_decisions', { translation_run_id: id })['decisions'] # Lexicon is not assigned to this run, and reads it anyway
  by_bot = rows.group_by { |d| d['recorded_by'] }.transform_values(&:size)
  rows.size == 10 && rows.map { |d| d['decision_id'] }.uniq.size == 10 && by_bot == { 'TR - Translator Team #1' => 5, 'TR - Translator Team #2' => 5 } &&
    rows.all? { |d| d['bot_name'] == 'Translator' }
end
check('10 Managers racing to approve (5) or reject (5) the same ruled run: exactly one outcome stands, the rest are retries or refusals') do
  id = META['outcome_run']
  replies = threads(10) { |i| [i.even? ? 'approved' : 'rejected', call('Manager', 'update_translation_run', { translation_run_id: id, status: i.even? ? 'approved' : 'rejected' })] }
  run = ok!('Manager', 'get_translation_run', { translation_run_id: id })['translation_run']
  winner = run['status']
  raise "no outcome: #{run['status']}" unless %w[approved rejected].include?(winner)

  fresh = replies.count { |_, (err, d)| !err && d['already_recorded'] == false }
  same = replies.select { |want, _| want == winner }
  other = replies.reject { |want, _| want == winner }
  fresh == 1 && same.none? { |_, (err, _)| err } && other.all? { |_, (err, text)| err && text.to_s.include?('final for bots') } && run['completed_at']
end
check('the Manager is refused an outcome while the Judge has not ruled') do
  error, text = call('Manager', 'update_translation_run', { translation_run_id: META['unruled_run'], status: 'approved' })
  error && text.to_s.include?('has not recorded a ruling')
end
check('5 different final verses written at once: all accepted, none lost (verified in the database afterwards)') do
  id = META['verse_run']
  texts = (1..5).map { |n| "concurrent final verse #{n}" }
  replies = threads(5) { |i| call('Manager', 'write_final_verse', { translation_run_id: id, verse_text: texts[i] }) }
  File.write(File.join(DIR, 'verse_race.json'), JSON.pretty_generate(texts))
  replies.none?(&:first)
end

# --- 4. hostile requests over the wire -----------------------------------------------------------
check('forbidden moves are refused over HTTP: no bot but the Manager touches a run, no impersonation, over-cap output, no edits') do
  id = META['pipeline'].first
  refusals = [
    call('Translator', 'update_translation_run', { translation_run_id: META['unruled_run'], status: 'approved' }),                  # not offered
    call('Judge', 'update_translation_run', { translation_run_id: META['unruled_run'], status: 'approved' }),                       # not even the Judge
    call('Translator', 'update_translation_run', { translation_run_id: META['unruled_run'], input_tokens: 5, token_bot: 'Judge' }), # no token reports
    call('Manager', 'update_translation_run', { translation_run_id: META['unruled_run'], status: 'queued' }),                       # only approved/rejected
    call('Manager', 'update_translation_run', { translation_run_id: META['unruled_run'], status: 'approved', current_round: 1, notes: 'x' }),
    call('Judge', 'record_decision', { translation_run_id: META['dedupe_run'], round_number: 1, output_type: 'ruling', output_text: 'x', bot_name: 'Translator' }),
    call('Judge', 'record_decision', { translation_run_id: META['dedupe_run'], round_number: 1, output_type: 'ruling', output_text: 'x', recorded_by: 'MG - Manager' }),
    call('Judge', 'write_final_verse', { translation_run_id: id, verse_text: 'x' }),
    call('Judge', 'record_decision', { translation_run_id: META['dedupe_run'], round_number: 1, output_type: 'ruling', output_text: 'a' * 200_001 }),
    call('Manager', 'record_decision', { translation_run_id: META['dedupe_run'], round_number: 1, output_type: 'draft', output_text: 'x' }),
    call('Lexicon', 'update_decision', { decision_id: 'DT-001', output_text: 'tampered' }),
    call('Judge', 'delete_decision', { decision_id: 'DT-001' }),
    call('Judge', 'create_translation_run', { corpus: 'Hebrew OT' }),
    call('Judge', 'create_rule', { rule_text: 'x' }),
    call('Judge', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'ruling', output_text: 'late' }) # run is approved
  ]
  refusals.all?(&:first)
end
check('every bot reads every run: Lexicon and Book Owner read a run that is not assigned to them') do
  %w[Lexicon Book\ Owner Rules\ Checker Judge Manager].all? do |bot|
    ok!(bot, 'list_decisions', { translation_run_id: META['team_run'] })['total'] == 10
  end
end
check('30 parallel reads of the live Book Brief all succeed and return the same answer') do
  answers = threads(30) { |i| call(TOKENS.keys[i % 5], 'get_book_brief', { book_brief_id: 'BB-001' }) }
  answers.none?(&:first) && answers.map { |_, d| d['book_brief']['version'] }.uniq == [1]
end

failed = $results.reject(&:last)
puts "\n#{$results.size - failed.size}/#{$results.size} live checks passed"
exit(failed.empty? ? 0 : 1)
