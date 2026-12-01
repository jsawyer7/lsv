require 'test_helper'

# One test per line of the "Corpus Sources" spec (it appears twice in the shared prompts). IDs match docs/spec_checklist.md.
class CorpusSourcesSpecTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  setup do
    heb = Language.unscoped.create!(code: 'hbo', name: 'Hebrew')
    grc = Language.unscoped.create!(code: 'grc', name: 'Greek')
    @wlc = Source.unscoped.create!(code: 'MT_WLC', name: 'WLC', language: heb)
    @alt = Source.unscoped.create!(code: 'MT_ALT', name: 'Alt Hebrew', language: heb)
    @sbl = Source.unscoped.create!(code: 'GRK_SBLGNT', name: 'SBLGNT', language: grc)
  end

  def bind(**a)
    CorpusSource.publish_new!({ corpus: 'Hebrew OT', source: @wlc, effective_date: Date.current, status: 'active' }.merge(a))
  end

  def insert_attrs(row, **o)
    row.attributes.except('id').merge(o)
  end

  test 'CS-1.1 Corpus Sources sits in the Governance menu alongside Rules and Workflow Rules' do
    sign_in spec_admin
    get admin_corpus_sources_path
    assert_response :success
    assert_equal ['Rules', 'Workflow Rules', 'Corpus Sources'], menu_items('Governance')
    assert_select "a[href='#{admin_corpus_sources_path}']"
  end

  test 'CS-1.2 each corpus is bound to the editions it may use so corpora cannot be mixed (enforced when a run is created)' do
    bind
    bind(corpus: 'Greek NT', source: @sbl)
    reader = bot_connection(nil, %w[governance])
    assert_equal ['MT_WLC'], mcp_data(reader, 'get_corpus_sources', { corpus: 'Hebrew OT' })['sources'].map { |s| s['source'] }
    assert_equal ['GRK_SBLGNT'], mcp_data(reader, 'get_corpus_sources', { corpus: 'Greek NT' })['sources'].map { |s| s['source'] }
    assert_empty mcp_data(reader, 'get_corpus_sources', { corpus: 'Quran' })['sources']
    verse = make_verse
    mixed = TranslationRun.new(corpus: 'Quran', source: verse.source, text_content: verse)
    refute mixed.valid?
    assert_match(/not an active Corpus Sources binding for Quran/, mixed.errors.full_messages.to_sentence)
    assert TranslationRun.new(corpus: 'Hebrew OT', source: verse.source, text_content: verse).valid?
  end

  test 'CS-2.1 corpus_sources_id is a stable unique CS-001 id' do
    a = bind
    b = bind(source: @alt)
    assert_equal %w[CS-001 CS-002], [a.corpus_sources_id, b.corpus_sources_id]
    v2 = a.publish_version!(effective_date: Date.current, status: 'active')
    assert_equal 'CS-001', v2.corpus_sources_id
    refute CorpusSource.new(insert_attrs(a, 'corpus_sources_id' => 'CS-1', 'version' => 5)).valid?
    db_rejects { a.update_columns(corpus_sources_id: 'CS-050') }
    assert_raises(ActiveRecord::StatementInvalid) { CorpusSource.new(insert_attrs(a, 'corpus_sources_id' => 'BAD-1', 'version' => 9, 'status' => 'draft', 'active' => false)).save!(validate: false) }
    assert_match(/\^CS-/, check_constraints(CorpusSource))
  end

  test 'CS-2.2 corpus is Hebrew OT, Greek OT/LXX, Greek NT or Quran' do
    assert_equal ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran'], CorpusSource::CORPORA
    CorpusSource::CORPORA.each_with_index { |c, i| assert bind(corpus: c, source: [@wlc, @alt, @sbl, @wlc][i]).persisted?, c }
    ['Bible', 'Greek OT (LXX)'].each { |c| refute CorpusSource.new(corpus: c, source: @wlc, effective_date: Date.current, status: 'draft').valid?, c }
    assert_match(/Hebrew OT.*Greek OT\/LXX.*Greek NT.*Quran/m, check_constraints(CorpusSource))
  end

  test 'CS-2.3 source_id is a foreign key to Sources' do
    assert CorpusSource.connection.foreign_keys(:corpus_sources).any? { |fk| fk.to_table == 'sources' && fk.column == 'source_id' }
    row = bind
    assert_raises(ActiveRecord::InvalidForeignKey) { CorpusSource.new(insert_attrs(row, 'corpus_sources_id' => 'CS-060', 'source_id' => 0, 'status' => 'draft', 'active' => false)).save!(validate: false) }
    refute @wlc.destroy, 'a bound source cannot be deleted'
  end

  test 'CS-2.4 active is a boolean that matches status' do
    assert_equal :boolean, CorpusSource.columns_hash['active'].type
    row = bind
    assert row.active
    draft = bind(corpus: 'Quran', source: @sbl, status: 'draft')
    refute draft.active
    assert_match(/active = \(status/i, check_constraints(CorpusSource).gsub('::text', ''))
  end

  test 'CS-2.5 version is an integer' do
    assert_equal :integer, CorpusSource.columns_hash['version'].type
    row = bind
    assert_equal [1, 2, 3], [row.version, (v2 = row.publish_version!(effective_date: Date.current, status: 'active')).version, v2.publish_version!(effective_date: Date.current, status: 'active').version]
    refute CorpusSource.new(insert_attrs(row, 'corpus_sources_id' => 'CS-070', 'version' => 0, 'status' => 'draft', 'active' => false)).valid?
  end

  test 'CS-2.6 effective_date is the date the row takes effect' do
    assert_equal :date, CorpusSource.columns_hash['effective_date'].type
    refute CorpusSource.columns_hash['effective_date'].null
    assert_equal Date.new(2027, 3, 1), bind(effective_date: Date.new(2027, 3, 1)).effective_date
    refute CorpusSource.new(corpus: 'Quran', source: @sbl, effective_date: nil, status: 'draft').valid?
  end

  test 'CS-2.7 status is active, retired or draft' do
    assert_equal %w[active retired draft], CorpusSource::STATUSES
    refute CorpusSource.new(corpus: 'Quran', source: @sbl, effective_date: Date.current, status: 'archived').valid?
    bind.retire!
    assert_equal 'retired', CorpusSource.sole.status
    assert_match(/active.*retired.*draft/m, check_constraints(CorpusSource))
  end

  test 'CS-3.1 unique constraint on corpus_sources_id plus version' do
    assert_includes index_columns(CorpusSource, unique: true), %w[corpus_sources_id version]
    row = bind
    assert_raises(ActiveRecord::RecordNotUnique) { CorpusSource.new(insert_attrs(row, 'status' => 'draft', 'active' => false)).save!(validate: false) }
  end

  test 'CS-3.2 old rows are never deleted' do
    row = bind
    refute row.destroy
    assert_raises(ActiveRecord::RecordNotDestroyed) { row.destroy! }
    db_rejects { CorpusSource.where(id: row.id).delete_all }
    db_rejects { CorpusSource.connection.execute('TRUNCATE corpus_sources') }
    sign_in spec_admin
    assert_raises(ActionController::RoutingError) { delete admin_corpus_source_path(row) }
    assert CorpusSource.exists?(row.id)
  end

  test 'CS-3.3 an update inserts the next version with active true and deactivates the previous row' do
    sign_in spec_admin
    post admin_corpus_sources_path, params: { corpus_source: { corpus: 'Hebrew OT', source_id: @wlc.id, effective_date: Date.current, status: 'active' } }
    v1 = CorpusSource.sole
    put admin_corpus_source_path(v1), params: { corpus_source: { source_id: @alt.id, effective_date: Date.current + 1, status: 'active' } }
    rows = CorpusSource.where(corpus_sources_id: 'CS-001').order(:version)
    assert_equal [[1, false, @wlc.id], [2, true, @alt.id]], rows.map { |r| [r.version, r.active, r.source_id] }
    assert_equal v1.id, rows.first.id
    assert_equal 1, CorpusSource.where(active: true, corpus_sources_id: 'CS-001').count
  end

  test 'CS-3.4 bots query WHERE active = true AND corpus = ?' do
    assert_match(/"corpus_sources"."active" = TRUE AND "corpus_sources"."corpus" = 'Hebrew OT'/, CorpusSource.active_for_corpus('Hebrew OT').to_sql)
    bind
    bind(source: @alt)
    bind(corpus: 'Greek NT', source: @sbl)
    bind(corpus: 'Quran', source: @sbl, status: 'draft')
    bind(corpus: 'Greek OT/LXX', source: @sbl).retire!
    reader = bot_connection(nil, %w[governance])
    assert_equal %w[MT_ALT MT_WLC], mcp_data(reader, 'get_corpus_sources', { corpus: 'Hebrew OT' })['sources'].map { |s| s['source'] }.sort
    %w[Quran Greek\ OT/LXX].each { |c| assert_empty mcp_data(reader, 'get_corpus_sources', { corpus: c })['sources'], c }
  end

  test 'CS-3.5 index on active and corpus' do
    assert_includes index_columns(CorpusSource), %w[active corpus]
  end

  test 'CS-4.1 bots may read through MCP but never write' do
    row = bind
    bot = bot_connection('Judge', %w[governance])
    assert_includes tool_names(bot), 'get_corpus_sources'
    refute LsvMcp::Tools::GetCorpusSources.writes?
    assert_db_rejects { LsvMcp::Tools::GetCorpusSources.send(:read_only) { CorpusSource.where(id: row.id).update_all(status: 'retired', active: false) } }
    assert_equal 'active', row.reload.status
  end

  test 'CS-4.2 there is no MCP override path' do
    row = bind
    all = bot_connection('Manager', GrokBotConnection::SCOPES.keys)
    assert_equal ['get_corpus_sources'], tool_names(all).grep(/corpus_source/)
    %w[create_corpus_source update_corpus_source delete_corpus_source retire_corpus_source set_corpus_source override_corpus_source].each do |name|
      assert mcp(all, name, { corpus_sources_id: row.corpus_sources_id }).first, name
    end
    LsvMcp::Server::TOOLS.select(&:writes?).each { |t| refute_match(/corpus.?source/i, t.input_schema.to_h.to_json + t.description) }
    assert_equal [1, 'active'], [CorpusSource.count, row.reload.status]
  end

  test 'CS-4.3 writes only through the admin dashboard, by an authorized admin' do
    row = bind
    params = { corpus_source: { corpus: 'Quran', source_id: @sbl.id, effective_date: Date.current, status: 'active' } }
    sign_in spec_member
    post admin_corpus_sources_path, params: params
    put admin_corpus_source_path(row), params: { corpus_source: { effective_date: Date.current, status: 'active' } }
    put retire_admin_corpus_source_path(row)
    sign_out spec_member
    post admin_corpus_sources_path, params: params
    assert_equal [1, true], [CorpusSource.count, row.reload.active]
    sign_in spec_admin
    post admin_corpus_sources_path, params: params
    assert_equal 2, CorpusSource.count
  end

  test 'CS-5.1 every read goes through MCP' do
    row = bind
    routes_for('corpus_source').each { |_verb, path| assert path.start_with?('/admin'), path }
    reader = bot_connection(nil, %w[governance])
    assert_equal row.corpus_sources_id, mcp_data(reader, 'get_corpus_sources', { corpus: 'Hebrew OT' })['sources'].first['corpus_sources_id']
  end

  test 'CS-5.2 nothing may be cached (server side): no-store and no validators' do
    bind
    reader = bot_connection(nil, %w[governance])
    mcp_data(reader, 'get_corpus_sources', { corpus: 'Hebrew OT' })
    no_cache_headers!
    mcp(reader, 'get_corpus_sources', { corpus: 'Bible' })
    no_cache_headers!
    assert_match(/do not reuse an earlier answer/, LsvMcp::Tools::GetCorpusSources.description)
  end

  test 'CS-5.3 the single source of truth is the LSV database: answers are live' do
    row = bind
    reader = bot_connection(nil, %w[governance])
    assert_equal 1, mcp_data(reader, 'get_corpus_sources', { corpus: 'Hebrew OT' })['count']
    sign_in spec_admin
    put retire_admin_corpus_source_path(row)
    sign_out spec_admin
    assert_equal 0, mcp_data(reader, 'get_corpus_sources', { corpus: 'Hebrew OT' })['count']
  end
end
