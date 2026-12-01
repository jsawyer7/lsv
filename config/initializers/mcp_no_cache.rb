# Nothing LSV answers over MCP may be cached by the Bot or by anything in between. The controller asks for
# no-store, but Rails normalises the header and Rack::ETag then adds a validator, so the final word is said
# here, on the way out of the stack, for /mcp only.
class McpNoCache
  CACHE_CONTROL = 'no-store, no-cache, max-age=0, must-revalidate'.freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    status, headers, body = @app.call(env)
    if env['PATH_INFO'].to_s.chomp('/') == '/mcp'
      %w[ETag Etag etag Last-Modified last-modified].each { |h| headers.delete(h) }
      headers['Cache-Control'] = CACHE_CONTROL
      headers['Pragma'] = 'no-cache'
      headers['Expires'] = '0'
    end
    [status, headers, body]
  end
end

Rails.application.config.middleware.insert_before Rack::ConditionalGet, McpNoCache
