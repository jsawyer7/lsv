# Helpers for the spec conformance suite (test/spec). Black-box: it talks to the admin dashboard and the
# real /mcp endpoint the way people and bots do.
module SpecHelpers
  def spec_admin
    @spec_admin ||= User.create!(email: "admin#{SecureRandom.hex(3)}@example.com", password: 'password123', confirmed_at: Time.current)
                        .tap { |u| u.update_columns(role: User.roles[:admin]) }
  end

  def spec_member
    @spec_member ||= User.create!(email: "member#{SecureRandom.hex(3)}@example.com", password: 'password123', confirmed_at: Time.current)
  end

  def bot_connection(bot_name, scopes)
    GrokBotConnection.create!(name: "#{bot_name || 'reader'} #{SecureRandom.hex(3)}", bot_name: bot_name, scopes: scopes)
  end

  def rpc(connection, method, params = nil)
    post '/mcp', params: { jsonrpc: '2.0', id: 1, method: method, params: params }.compact.to_json,
                 headers: { 'Content-Type' => 'application/json', 'Accept' => 'application/json, text/event-stream',
                            'MCP-Protocol-Version' => '2025-06-18', 'Authorization' => "Bearer #{connection.plain_token}" }
    JSON.parse(response.body)
  end

  # => [is_error, parsed JSON or text]. A call to an unknown tool counts as an error.
  def mcp(connection, name, args = {})
    reply = rpc(connection, 'tools/call', { name: name, arguments: args })
    return [true, reply['error']] unless reply['result']

    text = reply['result']['content'].first['text']
    [reply['result']['isError'] == true, (begin JSON.parse(text) rescue text end)]
  end

  def mcp_data(connection, name, args = {})
    error, data = mcp(connection, name, args)
    refute error, "#{name} failed: #{data}"
    data
  end

  def tool_names(connection)
    rpc(connection, 'tools/list')['result']['tools'].map { |t| t['name'] }
  end

  def menu_group(label)
    css_select('li.menu-item').find { |li| li.at_css('a.menu-toggle div')&.text == label }
  end

  def menu_items(label)
    menu_group(label).css('ul.menu-sub a div').map(&:text)
  end

  def routes_for(fragment)
    Rails.application.routes.routes.map { |r| [r.verb.to_s, r.path.spec.to_s] }.select { |_, path| path.include?(fragment) }
  end

  def index_columns(model, unique: nil)
    model.connection.indexes(model.table_name).select { |i| unique.nil? || i.unique == unique }.map(&:columns)
  end

  def check_constraints(model)
    model.connection.check_constraints(model.table_name).map(&:expression).join(' ')
  end

  # Statement-level rejection by the database (trigger / constraint), inside a savepoint.
  def db_rejects(&block)
    assert_db_rejects(&block)
  end

  def no_cache_headers!
    assert_match(/no-store/, response.headers['Cache-Control'].to_s)
    assert_match(/no-cache/, response.headers['Cache-Control'].to_s)
    assert_equal '0', response.headers['Expires']
    assert_equal 'no-cache', response.headers['Pragma']
    assert_nil response.headers['ETag']
    assert_nil response.headers['Last-Modified']
  end
end
