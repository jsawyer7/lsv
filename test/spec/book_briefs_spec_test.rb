require 'test_helper'

# One test per line of the "LSV Book Briefs" spec. IDs match docs/spec_checklist.md.
class BookBriefsSpecTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  setup do
    @gen = Book.unscoped.create!(code: 'GEN', std_name: 'Genesis')
    @exo = Book.unscoped.create!(code: 'EXO', std_name: 'Exodus')
  end

  def brief(**a)
    BookBrief.publish_new!({ book: @gen, corpus: 'Hebrew OT', brief_text: 'Literary context.', effective_date: Date.current, status: 'active' }.merge(a))
  end

  def attrs_for_insert(b, **o)
    b.attributes.except('id').merge(o)
  end

  test 'BB-1.1 table "Book Briefs" exists in the content tables, next to Books and Canon Books' do
    assert BookBrief.table_exists?
    sign_in spec_admin
    get admin_book_briefs_path
    assert_response :success
    items = menu_items('Data Tables')
    assert_includes items, 'Book Briefs'
    assert_equal 1, items.index('Book Briefs') - items.index('Canon Books'), 'directly after Canon Books'
    assert_operator (items.index('Book Briefs') - items.index('Books')).abs, :<=, 3
    assert_includes menu_items('Data Tables'), 'Books'
  end

  test 'BB-1.2 versioned summaries that the Book Owner reads before writing a context note' do
    b = brief
    b.publish_version!(brief_text: 'Second.', effective_date: Date.current, status: 'active')
    assert_equal [1, 2], BookBrief.where(book_brief_id: b.book_brief_id).order(:version).pluck(:version)
    owner = bot_connection('Book Owner', %w[book_briefs])
    assert_includes tool_names(owner), 'get_book_brief'
    assert_equal 'Second.', mcp_data(owner, 'get_book_brief', { book_brief_id: b.book_brief_id })['book_brief']['brief_text']
  end

  test 'BB-1.3 theology stays out: the rule is shown where briefs are written (software cannot judge content)' do
    sign_in spec_admin
    get new_admin_book_brief_path
    assert_match(/No theology/, response.body)
    assert_match(/Literary, historical and structural context only/, response.body)
    assert_match(/no theology/, LsvMcp::Tools::GetBookBrief.description)
  end

  test 'BB-2.1 book_brief_id is a stable unique BB-001 id that never changes across versions' do
    a = brief
    b = brief(book: @exo)
    assert_equal %w[BB-001 BB-002], [a.book_brief_id, b.book_brief_id]
    v2 = a.publish_version!(brief_text: 'v2', effective_date: Date.current, status: 'active')
    assert_equal a.book_brief_id, v2.book_brief_id
    refute BookBrief.new(attrs_for_insert(a, 'book_brief_id' => 'BB-1', 'version' => 9)).valid?
    refute a.reload.update(book_brief_id: 'BB-077')
    db_rejects { a.update_columns(book_brief_id: 'BB-077') }
    assert_raises(ActiveRecord::StatementInvalid) { BookBrief.new(attrs_for_insert(a, 'book_brief_id' => 'BAD-1', 'version' => 9, 'status' => 'draft', 'active' => false)).save!(validate: false) }
    assert_equal 'BB-001', a.reload.book_brief_id
  end

  test 'BB-2.2 book_id is a foreign key to Books' do
    assert BookBrief.connection.foreign_keys(:book_briefs).any? { |fk| fk.to_table == 'books' && fk.column == 'book_id' }
    b = brief
    assert_raises(ActiveRecord::InvalidForeignKey) { BookBrief.new(attrs_for_insert(b, 'book_brief_id' => 'BB-050', 'book_id' => 0, 'status' => 'draft', 'active' => false)).save!(validate: false) }
    assert_equal @gen, b.book
  end

  test 'BB-2.3 corpus is Hebrew OT, Greek OT/LXX, Greek NT or Quran' do
    assert_equal ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran'], BookBrief::CORPORA
    BookBrief::CORPORA.each { |c| assert brief(corpus: c).persisted?, c }
    ['Bible', 'Greek OT (LXX)', 'hebrew ot', ''].each { |c| refute BookBrief.new(book: @gen, corpus: c, brief_text: 'x', effective_date: Date.current, status: 'draft').valid?, c }
    assert_match(/Hebrew OT.*Greek OT\/LXX.*Greek NT.*Quran/m, check_constraints(BookBrief))
  end

  test 'BB-2.4 brief_text stores the full summary text' do
    text = ("βίβλος — בְּרֵאשִׁית\nSecond line. " * 5000)
    b = brief(brief_text: text)
    assert_equal :text, BookBrief.columns_hash['brief_text'].type
    assert_equal text, b.reload.brief_text
    refute BookBrief.new(book: @gen, corpus: 'Quran', brief_text: ' ', effective_date: Date.current, status: 'draft').valid?
  end

  test 'BB-2.5 version is an integer that increases each time the text changes' do
    assert_equal :integer, BookBrief.columns_hash['version'].type
    b = brief
    assert_equal 1, b.version
    v2 = b.publish_version!(brief_text: 'two', effective_date: Date.current, status: 'active')
    v3 = v2.publish_version!(brief_text: 'three', effective_date: Date.current, status: 'active')
    assert_equal [2, 3], [v2.version, v3.version]
    refute BookBrief.new(attrs_for_insert(b, 'book_brief_id' => 'BB-060', 'version' => 0, 'status' => 'draft', 'active' => false)).valid?
  end

  test 'BB-2.6 active is a boolean, true only for the live version' do
    assert_equal :boolean, BookBrief.columns_hash['active'].type
    b = brief
    v2 = b.publish_version!(brief_text: 'two', effective_date: Date.current, status: 'active')
    assert_equal [false, true], [b.reload.active, v2.active]
    assert_equal 1, BookBrief.where(book_brief_id: b.book_brief_id, active: true).count
  end

  test 'BB-2.7 effective_date is a required date' do
    assert_equal :date, BookBrief.columns_hash['effective_date'].type
    refute BookBrief.columns_hash['effective_date'].null
    refute BookBrief.new(book: @gen, corpus: 'Quran', brief_text: 'x', effective_date: nil, status: 'draft').valid?
    assert_equal Date.new(2026, 1, 2), brief(effective_date: Date.new(2026, 1, 2)).effective_date
  end

  test 'BB-2.8 status is active, retired or draft' do
    assert_equal %w[active retired draft], BookBrief::STATUSES
    %w[active draft].each { |s| assert brief(corpus: s == 'draft' ? 'Quran' : 'Hebrew OT', status: s).persisted? }
    brief(corpus: 'Greek NT').retire!
    refute BookBrief.new(book: @gen, corpus: 'Quran', brief_text: 'x', effective_date: Date.current, status: 'archived').valid?
    assert_match(/active.*retired.*draft/m, check_constraints(BookBrief))
  end

  test 'BB-2.9 updated_by records the admin who saved each version (only admins can save)' do
    sign_in spec_admin
    post admin_book_briefs_path, params: { book_brief: { book_id: @gen.id, corpus: 'Hebrew OT', brief_text: 'x', effective_date: Date.current, status: 'active' } }
    first = BookBrief.sole
    assert_equal spec_admin, first.updated_by
    assert_equal 'bigint', BookBrief.columns_hash['updated_by_id'].sql_type
    assert BookBrief.connection.foreign_keys(:book_briefs).any? { |fk| fk.to_table == 'users' }
  end

  test 'BB-3.1 unique constraint on book_brief_id plus version' do
    assert_includes index_columns(BookBrief, unique: true), %w[book_brief_id version]
    b = brief
    assert_raises(ActiveRecord::RecordNotUnique) do
      BookBrief.new(attrs_for_insert(b, 'active' => false, 'status' => 'draft')).save!(validate: false)
    end
  end

  test 'BB-3.2 old rows are never deleted' do
    b = brief
    refute b.destroy
    assert_raises(ActiveRecord::RecordNotDestroyed) { b.destroy! }
    db_rejects { BookBrief.where(id: b.id).delete_all }
    db_rejects { BookBrief.connection.execute('DELETE FROM book_briefs') }
    db_rejects { BookBrief.connection.execute('TRUNCATE book_briefs') }
    refute @gen.destroy
    sign_in spec_admin
    assert_raises(ActionController::RoutingError) { delete admin_book_brief_path(b) }
    assert BookBrief.exists?(b.id)
  end

  test 'BB-3.3 an update inserts a new row with the next version, active true, and deactivates the previous one' do
    sign_in spec_admin
    post admin_book_briefs_path, params: { book_brief: { book_id: @gen.id, corpus: 'Hebrew OT', brief_text: 'one', effective_date: Date.current, status: 'active' } }
    v1 = BookBrief.sole
    assert_no_difference -> { BookBrief.where(book_brief_id: 'BB-001').where(version: 1).count } do
      put admin_book_brief_path(v1), params: { book_brief: { brief_text: 'two', effective_date: Date.current, status: 'active' } }
    end
    rows = BookBrief.where(book_brief_id: v1.book_brief_id).order(:version)
    assert_equal [[1, false, 'one'], [2, true, 'two']], rows.map { |r| [r.version, r.active, r.brief_text] }
    assert_equal v1.id, rows.first.id, 'the old row is kept, not replaced'
    assert_equal 2, BookBrief.count
  end

  test 'BB-3.4 bots always query WHERE book_brief_id = ? AND active = true' do
    sql = BookBrief.where(book_brief_id: 'BB-001', active: true).to_sql
    assert_match(/"book_brief_id" = 'BB-001' AND "book_briefs"."active" = TRUE/, sql)
    b = brief
    reader = bot_connection(nil, %w[book_briefs])
    v2 = b.publish_version!(brief_text: 'live', effective_date: Date.current, status: 'active')
    assert_equal ['live', v2.version], mcp_data(reader, 'get_book_brief', { book_brief_id: 'BB-001' })['book_brief'].values_at('brief_text', 'version')
    v2.publish_version!(brief_text: 'only a draft', effective_date: Date.current, status: 'draft')
    assert_equal 'live', mcp_data(reader, 'get_book_brief', { book_brief_id: 'BB-001' })['book_brief']['brief_text']
    BookBrief.active_for('BB-001').retire!
    assert mcp(reader, 'get_book_brief', { book_brief_id: 'BB-001' }).first
  end

  test 'BB-3.5 index on active, book_id, corpus' do
    assert_includes index_columns(BookBrief), %w[active book_id corpus]
  end

  test 'BB-4.1 bots read Book Briefs through MCP and never write' do
    b = brief
    bot = bot_connection('Book Owner', %w[book_briefs])
    assert_equal ['get_book_brief'], tool_names(bot)
    assert_equal true, LsvMcp::Tools::GetBookBrief.annotations_value.read_only_hint
    refute LsvMcp::Tools::GetBookBrief.writes?
    assert mcp_data(bot, 'get_book_brief', { book_brief_id: b.book_brief_id })
    assert_db_rejects { LsvMcp::Tools::GetBookBrief.send(:read_only) { BookBrief.where(id: b.id).update_all(status: 'retired', active: false) } }
    assert_equal 'active', b.reload.status
  end

  test 'BB-4.2 there is no MCP override path to change a brief' do
    b = brief
    all_scopes = bot_connection('Manager', GrokBotConnection::SCOPES.keys)
    names = tool_names(all_scopes)
    assert_empty names.grep(/brief/) - ['get_book_brief']
    LsvMcp::Server::TOOLS.select(&:writes?).each do |t|
      refute_match(/brief/i, t.input_schema.to_h.to_json + t.description, "#{t.tool_name} must not touch briefs")
    end
    %w[create_book_brief update_book_brief delete_book_brief retire_book_brief set_book_brief override_book_brief].each do |name|
      assert mcp(all_scopes, name, { book_brief_id: b.book_brief_id, brief_text: 'hacked' }).first, name
    end
    assert_equal ['Literary context.', 1], [b.reload.brief_text, BookBrief.count]
  end

  test 'BB-4.3 writes only through the admin dashboard, by an authorized admin' do
    b = brief
    params = { book_brief: { book_id: @exo.id, corpus: 'Hebrew OT', brief_text: 'x', effective_date: Date.current, status: 'active' } }
    sign_in spec_member
    post admin_book_briefs_path, params: params
    put admin_book_brief_path(b), params: { book_brief: { brief_text: 'hacked', effective_date: Date.current, status: 'active' } }
    put retire_admin_book_brief_path(b)
    sign_out spec_member
    post admin_book_briefs_path, params: params
    assert_equal [1, true, 'Literary context.'], [BookBrief.count, b.reload.active, b.brief_text]
    sign_in spec_admin
    post admin_book_briefs_path, params: params
    assert_equal 2, BookBrief.count
    assert_equal [], BookBrief.connection.select_values("SELECT 1 WHERE false")
  end

  test 'BB-5.1 every read goes through MCP: outside /admin the only way to a brief is /mcp' do
    b = brief
    routes_for('book_brief').each { |_verb, path| assert path.start_with?('/admin'), path }
    assert_empty routes_for('/api').select { |_, p| p.include?('brief') }
    reader = bot_connection(nil, %w[book_briefs])
    assert_equal b.book_brief_id, mcp_data(reader, 'get_book_brief', { book_brief_id: b.book_brief_id })['book_brief']['book_brief_id']
    assert_raises(ActionController::RoutingError) { get "/book_briefs/#{b.id}" }
  end

  test 'BB-5.2 nothing may be cached: MCP answers carry no-store and no validators (server side of "cache nothing")' do
    b = brief
    reader = bot_connection(nil, %w[book_briefs])
    mcp_data(reader, 'get_book_brief', { book_brief_id: b.book_brief_id })
    no_cache_headers!
    rpc(reader, 'tools/list')
    no_cache_headers!
    mcp(reader, 'get_book_brief', { book_brief_id: 'BB-999' })
    no_cache_headers!
    post '/mcp', params: '{}', headers: { 'Content-Type' => 'application/json' }
    assert_response :unauthorized
    no_cache_headers!
    assert_match(/never cache|re-fetch|live/i, LsvMcp::Server::INSTRUCTIONS + LsvMcp::Tools::GetBookBrief.description)
  end

  test 'BB-5.3 the single source of truth is the LSV database: every answer is live' do
    b = brief
    reader = bot_connection(nil, %w[book_briefs])
    assert_equal 'Literary context.', mcp_data(reader, 'get_book_brief', { book_brief_id: b.book_brief_id })['book_brief']['brief_text']
    sign_in spec_admin
    put admin_book_brief_path(b), params: { book_brief: { brief_text: 'Changed in the admin.', effective_date: Date.current, status: 'active' } }
    sign_out spec_admin
    assert_equal ['Changed in the admin.', 2], mcp_data(reader, 'get_book_brief', { book_brief_id: b.book_brief_id })['book_brief'].values_at('brief_text', 'version')
  end
end
