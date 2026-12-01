# Plays the six bots over REAL HTTP against a running server (plain Ruby, no Rails: it is a separate process,
# like Grok). Usage: ruby script/simulation/drive.rb http://127.0.0.1:3999 <sim dir>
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
check('only the Manager is offered write_final_verse; Lexicon and Book Owner cannot move runs') do
  names = TOKENS.keys.to_h { |b| [b, rpc(TOKENS[b], 'tools/list').last.dig('result', 'tools').map { |t| t['name'] }] }
  names['Manager'].include?('write_final_verse') && (names.keys - ['Manager']).none? { |b| names[b].include?('write_final_verse') } &&
    ['Lexicon', 'Book Owner'].none? { |b| names[b].include?('update_translation_run') }
end
check('missing, wrong and malformed tokens get 401 with no-store') do
  [nil, 'lsv_nope', 'Bearer'].all? { |t| r, = rpc(t, 'tools/list'); r.code == '401' && r['cache-control'].to_s.include?('no-store') }
end

# --- 2. six full pipelines in parallel (each walked by the five bots and the Manager) --------------
check("#{META['pipeline'].size} verses go queued -> approved -> final verse, in parallel, with no cross-talk") do
  threads(META['pipeline'].size) do |i|
    id = META['pipeline'][i]
    ok!('Manager', 'update_translation_run', { translation_run_id: id, status: 'in_progress', input_tokens: 10, output_tokens: 1 })
    ok!('Lexicon', 'get_book_brief', { book: 'GEN', corpus: 'Hebrew OT' })
    ok!('Lexicon', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'word_file', output_text: "words #{id}", client_request_id: "lex-#{id}" })
    ok!('Book Owner', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'context_note', output_text: "context #{id}", client_request_id: "bo-#{id}" })
    seen = ok!('Translator', 'list_decisions', { translation_run_id: id })['decisions']
    raise "Translator saw #{seen.size} rows" unless seen.map { |d| d['bot_name'] } == ['Lexicon', 'Book Owner']
    ok!('Translator', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'draft', output_text: "draft #{id}", client_request_id: "tr-#{id}", confidence: 'medium' })
    ok!('Translator', 'update_translation_run', { translation_run_id: id, status: 'rules_review', input_tokens: 100, output_tokens: 10 })
    ok!('Rules Checker', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'review', output_text: "review #{id}", client_request_id: "rc-#{id}" })
    ok!('Rules Checker', 'update_translation_run', { translation_run_id: id, status: 'judge_review', input_tokens: 60, output_tokens: 6 })
    ok!('Judge', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'ruling', output_text: "ruling #{id}", client_request_id: "j-#{id}" })
    ok!('Judge', 'update_translation_run', { translation_run_id: id, status: 'approved', input_tokens: 30, output_tokens: 3 })
    ok!('Manager', 'write_final_verse', { translation_run_id: id, verse_text: "final verse of #{id}" })
    full = ok!('Judge', 'list_decisions', { translation_run_id: id })['decisions']
    raise "#{id} trail wrong: #{full.map { |d| d['bot_name'] }}" unless full.map { |d| d['bot_name'] } == ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge']
    raise "#{id} trail contains another run's rows" unless full.all? { |d| d['output_text'].end_with?(id) } && full.all? { |d| d['translation_run_id'] == id }
  end
  META['pipeline'].all? { |id| ok!('Manager', 'get_translation_run', { translation_run_id: id })['translation_run']['status'] == 'approved' }
end

# --- 3. races on ONE run ------------------------------------------------------------------------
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
check('10 simultaneous token reports are all counted (no lost updates)') do
  id = META['token_run']
  replies = threads(10) { call('Translator', 'update_translation_run', { translation_run_id: id, input_tokens: 10, output_tokens: 1 }) }
  totals = ok!('Judge', 'get_translation_run', { translation_run_id: id })['translation_run']['token_counts']['Translator']
  replies.none?(&:first) && totals['input_tokens'] == 100 && totals['output_tokens'] == 10 && totals['calls'] == 10
end
check('10 bots racing to start the same queued run: exactly one wins, the round never skips') do
  id = META['start_run']
  replies = threads(10) { call('Manager', 'update_translation_run', { translation_run_id: id, status: 'in_progress' }) }
  run = ok!('Manager', 'get_translation_run', { translation_run_id: id })['translation_run']
  replies.count { |e, _| !e } == 1 && run['status'] == 'in_progress' && run['current_round'] == 1
end
check('5 different final verses written at once: all accepted, none lost (verified in the database afterwards)') do
  id = META['verse_run']
  texts = (1..5).map { |n| "concurrent final verse #{n}" }
  replies = threads(5) { |i| call('Manager', 'write_final_verse', { translation_run_id: id, verse_text: texts[i] }) }
  File.write(File.join(DIR, 'verse_race.json'), JSON.pretty_generate(texts))
  replies.none?(&:first)
end

# --- 4. hostile requests over the wire -----------------------------------------------------------
check('forbidden moves are refused over HTTP: approve as non-Judge, speak as another bot, write as non-Manager, over-cap output') do
  id = META['pipeline'].first
  refusals = [
    call('Translator', 'update_translation_run', { translation_run_id: META['start_run'], status: 'approved' }),
    call('Judge', 'record_decision', { translation_run_id: META['dedupe_run'], round_number: 1, output_type: 'ruling', output_text: 'x', bot_name: 'Translator' }),
    call('Judge', 'write_final_verse', { translation_run_id: id, verse_text: 'x' }),
    call('Judge', 'record_decision', { translation_run_id: META['dedupe_run'], round_number: 1, output_type: 'ruling', output_text: 'a' * 200_001 }),
    call('Lexicon', 'update_decision', { decision_id: 'DT-001', output_text: 'tampered' }),
    call('Judge', 'record_decision', { translation_run_id: id, round_number: 1, output_type: 'ruling', output_text: 'late' }) # run is approved
  ]
  refusals.all?(&:first)
end
check('30 parallel reads of the live Book Brief all succeed and return the same answer') do
  answers = threads(30) { |i| call(TOKENS.keys[i % 5], 'get_book_brief', { book_brief_id: 'BB-001' }) }
  answers.none?(&:first) && answers.map { |_, d| d['book_brief']['version'] }.uniq == [1]
end

failed = $results.reject(&:last)
puts "\n#{$results.size - failed.size}/#{$results.size} live checks passed"
exit(failed.empty? ? 0 : 1)
