require 'test_helper'

class AdminBookBriefsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  setup do
    @admin = User.create!(email: 'admin@example.com', password: 'password123', confirmed_at: Time.current)
    @admin.update_columns(role: User.roles[:admin])
    @user = User.create!(email: 'user@example.com', password: 'password123', confirmed_at: Time.current)
    @book = Book.create!(code: 'GEN', std_name: 'Genesis')
  end

  test 'an admin creates a brief, revises it into version 2, and retires it' do
    sign_in @admin
    get new_admin_book_brief_path
    assert_response :success

    post admin_book_briefs_path, params: { book_brief: { book_id: @book.id, corpus: 'Hebrew OT',
                                                         brief_text: 'Origins narrative.', effective_date: Date.current, status: 'active' } }
    brief = BookBrief.find_by!(book_brief_id: 'BB-001')
    assert_redirected_to admin_book_brief_path(brief)
    assert_equal @admin, brief.updated_by

    get edit_admin_book_brief_path(brief)
    assert_response :success
    put admin_book_brief_path(brief), params: { book_brief: { brief_text: 'Revised.', effective_date: Date.current, status: 'active',
                                                              book_id: @other_id, corpus: 'Quran' } }
    assert_equal [1, 2], BookBrief.where(book_brief_id: 'BB-001').order(:version).pluck(:version)
    assert_equal 'Hebrew OT', BookBrief.active_for('BB-001').corpus
    assert_equal 'Revised.', BookBrief.active_for('BB-001').brief_text

    get admin_book_briefs_path
    assert_response :success
    get admin_book_brief_path(BookBrief.active_for('BB-001'))
    assert_response :success
    assert_match 'Version history', response.body

    put retire_admin_book_brief_path(BookBrief.active_for('BB-001'))
    assert_nil BookBrief.active_for('BB-001')
  end

  test 'there is no delete route' do
    sign_in @admin
    brief = BookBrief.publish_new!(book: @book, corpus: 'Hebrew OT', brief_text: 'x', effective_date: Date.current, status: 'active')
    assert_no_difference -> { BookBrief.count } do
      assert_raises(ActionController::RoutingError) { delete admin_book_brief_path(brief) }
    end
  end

  test 'a non-admin cannot write' do
    sign_in @user
    assert_no_difference -> { BookBrief.count } do
      post admin_book_briefs_path, params: { book_brief: { book_id: @book.id, corpus: 'Hebrew OT', brief_text: 'x',
                                                           effective_date: Date.current, status: 'active' } }
    end
    assert_response :redirect
  end

  test 'a non-admin cannot revise or retire, and nothing changes' do
    brief = BookBrief.publish_new!(book: @book, corpus: 'Hebrew OT', brief_text: 'x', effective_date: Date.current, status: 'active')
    sign_in @user
    put admin_book_brief_path(brief), params: { book_brief: { brief_text: 'hacked', effective_date: Date.current, status: 'active' } }
    put retire_admin_book_brief_path(brief)
    assert_equal 1, BookBrief.count
    assert_equal ['x', true], BookBrief.first.values_at(:brief_text, :active)
  end

  test 'invalid input re-renders the form and writes nothing' do
    sign_in @admin
    assert_no_difference -> { BookBrief.count } do
      post admin_book_briefs_path, params: { book_brief: { book_id: @book.id, corpus: 'Hebrew OT', brief_text: '', effective_date: Date.current, status: 'active' } }
    end
    assert_response :unprocessable_entity
  end

  test 'a revision of an old version is refused' do
    sign_in @admin
    v1 = BookBrief.publish_new!(book: @book, corpus: 'Hebrew OT', brief_text: 'x', effective_date: Date.current, status: 'active')
    v1.publish_version!(brief_text: 'y', effective_date: Date.current, status: 'active')
    put admin_book_brief_path(v1), params: { book_brief: { brief_text: 'z', effective_date: Date.current, status: 'active' } }
    assert_equal 2, BookBrief.count
  end
end
