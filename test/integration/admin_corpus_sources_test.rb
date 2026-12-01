require 'test_helper'

class AdminCorpusSourcesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  setup do
    @admin = User.create!(email: 'admin@example.com', password: 'password123', confirmed_at: Time.current)
    @admin.update_columns(role: User.roles[:admin])
    @user = User.create!(email: 'user@example.com', password: 'password123', confirmed_at: Time.current)
    heb = Language.unscoped.create!(code: 'hbo', name: 'Hebrew')
    @wlc = Source.unscoped.create!(code: 'MT_WLC', name: 'WLC', language: heb)
    @alt = Source.unscoped.create!(code: 'MT_ALT', name: 'Alt', language: heb)
  end

  def row
    CorpusSource.publish_new!(corpus: 'Hebrew OT', source: @wlc, effective_date: Date.current, status: 'active')
  end

  test 'Governance menu lists Corpus Sources and Data Tables lists Book Briefs' do
    sign_in @admin
    get admin_corpus_sources_path
    assert_response :success
    assert_select 'a.menu-toggle div', text: 'Governance'
    assert_select "a[href='#{admin_corpus_sources_path}'] div", text: 'Corpus Sources'
    assert_select "a[href='#{admin_book_briefs_path}'] div", text: 'Book Briefs'
    get admin_book_briefs_path
    assert_select "li.menu-item.active a[href='#{admin_book_briefs_path}']"
  end

  test 'an admin creates, revises (new version, source swap) and retires a binding' do
    sign_in @admin
    get new_admin_corpus_source_path
    assert_response :success
    post admin_corpus_sources_path, params: { corpus_source: { corpus: 'Hebrew OT', source_id: @wlc.id, effective_date: Date.current, status: 'active' } }
    cs = CorpusSource.find_by!(corpus_sources_id: 'CS-001')
    assert_redirected_to admin_corpus_source_path(cs)
    assert_equal @admin, cs.updated_by

    get edit_admin_corpus_source_path(cs)
    assert_response :success
    put admin_corpus_source_path(cs), params: { corpus_source: { source_id: @alt.id, effective_date: Date.current, status: 'active', corpus: 'Quran' } }
    assert_equal [1, 2], CorpusSource.where(corpus_sources_id: 'CS-001').order(:version).pluck(:version)
    latest = CorpusSource.active_for_corpus('Hebrew OT').sole
    assert_equal [2, 'Hebrew OT', @alt.id], [latest.version, latest.corpus, latest.source_id]
    refute cs.reload.active?

    get admin_corpus_sources_path
    assert_response :success
    get admin_corpus_source_path(latest)
    assert_response :success
    assert_match 'Version history', response.body

    put retire_admin_corpus_source_path(latest)
    assert_empty CorpusSource.active_for_corpus('Hebrew OT')
  end

  test 'invalid input re-renders the form and writes nothing' do
    sign_in @admin
    assert_no_difference -> { CorpusSource.count } do
      post admin_corpus_sources_path, params: { corpus_source: { corpus: 'Hebrew OT', source_id: @wlc.id, effective_date: '', status: 'active' } }
    end
    assert_response :unprocessable_entity
  end

  test 'a revision of an old version is refused' do
    sign_in @admin
    v1 = row
    v1.publish_version!(effective_date: Date.current, status: 'active')
    assert_no_difference -> { CorpusSource.count } do
      put admin_corpus_source_path(v1), params: { corpus_source: { effective_date: Date.current, status: 'active' } }
    end
  end

  test 'there is no delete route' do
    sign_in @admin
    cs = row
    assert_no_difference -> { CorpusSource.count } do
      assert_raises(ActionController::RoutingError) { delete admin_corpus_source_path(cs) }
    end
  end

  test 'a non-admin and a signed-out visitor cannot read or write anything' do
    cs = row
    sign_in @user
    assert_no_difference -> { CorpusSource.count } do
      post admin_corpus_sources_path, params: { corpus_source: { corpus: 'Quran', source_id: @wlc.id, effective_date: Date.current, status: 'active' } }
      put admin_corpus_source_path(cs), params: { corpus_source: { effective_date: Date.current, status: 'active' } }
    end
    put retire_admin_corpus_source_path(cs)
    assert cs.reload.active?
    assert_equal 1, CorpusSource.count
    sign_out @user
    post admin_corpus_sources_path, params: { corpus_source: { corpus: 'Quran', source_id: @wlc.id, effective_date: Date.current, status: 'active' } }
    assert_equal 1, CorpusSource.count
  end
end
