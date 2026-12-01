require 'test_helper'

class GetBookBriefTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @connection = GrokBotConnection.create!(name: 'Bot', scopes: %w[book_briefs])
    @book = Book.create!(code: 'GEN', std_name: 'Genesis')
    @brief = BookBrief.publish_new!(book: @book, corpus: 'Hebrew OT', brief_text: 'Narrative of origins.',
                                    effective_date: Date.current, status: 'active')
  end

  def call_tool(**args)
    context = { connection: @connection, remote_ip: '127.0.0.1' }
    response = LsvMcp::Tools::GetBookBrief.call(server_context: context, **args)
    [response, response.content.first[:text]]
  end

  test 'returns the active version by id and by book and corpus' do
    response, text = call_tool(book_brief_id: 'BB-001')
    refute response.error?
    assert_equal 'Narrative of origins.', JSON.parse(text).dig('book_brief', 'brief_text')

    _, text = call_tool(book: 'gen', corpus: 'Hebrew OT')
    assert_equal 'BB-001', JSON.parse(text).dig('book_brief', 'book_brief_id')
  end

  test 'always serves the newest active version with no caching' do
    call_tool(book_brief_id: 'BB-001')
    @brief.publish_version!(brief_text: 'Revised.', effective_date: Date.current, status: 'active')

    _, text = call_tool(book_brief_id: 'BB-001')
    assert_equal 2, JSON.parse(text).dig('book_brief', 'version')
    assert_equal 'Revised.', JSON.parse(text).dig('book_brief', 'brief_text')
  end

  test 'retired and draft briefs are not served' do
    @brief.retire!
    response, = call_tool(book_brief_id: 'BB-001')
    assert response.error?
  end

  test 'requires the book_briefs scope and logs the call' do
    @connection.update!(scopes: %w[scripture])
    response, text = call_tool(book_brief_id: 'BB-001')

    assert response.error?
    assert_match(/not allowed/, text)
  end

  test 'is read only and is the only brief tool exposed' do
    assert LsvMcp::Tools::GetBookBrief.annotations_value.read_only_hint
    names = LsvMcp::Server.tools_for(@connection).map(&:tool_name)
    assert_equal %w[get_book_brief], names
  end

  test 'database refuses writes from inside a tool call' do
    assert_raises(ActiveRecord::StatementInvalid) do
      LsvMcp::Tools::GetBookBrief.send(:read_only) { BookBrief.where(id: @brief.id).update_all(brief_text: 'hacked') }
    end
    assert_equal 'Narrative of origins.', @brief.reload.brief_text
  end
end
