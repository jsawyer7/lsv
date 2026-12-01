require 'test_helper'

class BookBriefTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @book = Book.create!(code: 'GEN', std_name: 'Genesis')
    @other = Book.create!(code: 'EXO', std_name: 'Exodus')
  end

  def create_brief(**attrs)
    BookBrief.publish_new!({ book: @book, corpus: 'Hebrew OT', brief_text: 'v1 text', effective_date: Date.current,
                             status: 'active' }.merge(attrs))
  end

  test 'assigns stable sequential ids and starts at version 1' do
    first = create_brief
    second = create_brief(book: @other)

    assert_equal 'BB-001', first.book_brief_id
    assert_equal 'BB-002', second.book_brief_id
    assert_equal 1, first.version
    assert first.active?
  end

  test 'a new version retires the old one and keeps it' do
    v1 = create_brief
    v2 = v1.publish_version!(brief_text: 'v2 text', effective_date: Date.current, status: 'active')

    assert_equal 2, v2.version
    assert_equal v1.book_brief_id, v2.book_brief_id
    assert v2.active?
    refute v1.reload.active?
    assert_equal 'retired', v1.status
    assert_equal 'v1 text', v1.brief_text
    assert_equal v2, BookBrief.active_for('BB-001')
    assert_equal 1, BookBrief.where(book_brief_id: 'BB-001', active: true).count
  end

  test 'a draft version leaves the active one untouched and is not visible to bots' do
    v1 = create_brief
    draft = v1.publish_version!(brief_text: 'draft', effective_date: Date.current, status: 'draft')

    refute draft.active?
    assert_equal v1, BookBrief.active_for('BB-001')
  end

  test 'published content cannot be edited in place or deleted' do
    brief = create_brief

    refute brief.update(brief_text: 'changed')
    assert_match(/insert a new version/, brief.errors.full_messages.to_sentence)
    refute brief.destroy
    assert BookBrief.exists?(brief.id)
  end

  test 'version is unique per brief and only one brief is active per book and corpus' do
    brief = create_brief
    dup = BookBrief.new(brief.attributes.except('id').merge('active' => false, 'status' => 'draft'))
    refute dup.valid?

    clash = BookBrief.new(book: @book, corpus: 'Hebrew OT', brief_text: 'x', effective_date: Date.current, status: 'active', version: 1)
    refute clash.valid?
    assert_match(/already the active brief/, clash.errors.full_messages.to_sentence)

    other_corpus = create_brief(corpus: 'Greek OT/LXX')
    assert other_corpus.active?
  end

  test 'database rejects two active rows for one brief' do
    brief = create_brief
    assert_raises(ActiveRecord::RecordNotUnique) do
      BookBrief.new(brief.attributes.except('id').merge('version' => 2)).save!(validate: false)
    end
  end

  test 'retire turns a brief off for bots' do
    brief = create_brief
    brief.retire!

    assert_nil BookBrief.active_for('BB-001')
    assert_equal 'retired', brief.reload.status
  end

  test 'rejects unknown corpus and status' do
    refute BookBrief.new(book: @book, corpus: 'Other', brief_text: 'x', effective_date: Date.current, status: 'active').valid?
    refute BookBrief.new(book: @book, corpus: 'Quran', brief_text: 'x', effective_date: Date.current, status: 'bogus').valid?
  end

  test 'schema matches the spec' do
    cols = BookBrief.columns_hash
    assert_equal %w[active book_brief_id book_id brief_text corpus created_at effective_date id status updated_at updated_by_id version], cols.keys.sort
    assert_equal [:boolean, :integer, :date, :text], cols.values_at('active', 'version', 'effective_date', 'brief_text').map(&:type)
    indexes = BookBrief.connection.indexes(:book_briefs)
    assert indexes.any? { |i| i.columns == %w[book_brief_id version] && i.unique && i.where.nil? }
    assert indexes.any? { |i| i.columns == %w[active book_id corpus] }
    assert BookBrief.connection.foreign_keys(:book_briefs).any? { |fk| fk.to_table == 'books' && fk.column == 'book_id' }
  end

  test 'bots query WHERE book_brief_id = ? AND active = true' do
    assert_match(/"book_brief_id" = 'BB-001' AND "book_briefs"."active" = TRUE/, BookBrief.where(book_brief_id: 'BB-001', active: true).to_sql)
    brief = create_brief
    brief.publish_version!(brief_text: 'v2', effective_date: Date.current, status: 'active')
    assert_equal 'v2', BookBrief.where(book_brief_id: 'BB-001', active: true).sole.brief_text
  end

  test 'immutable columns and a book with briefs cannot be deleted' do
    brief = create_brief
    %w[corpus book_id version effective_date book_brief_id].each do |attr|
      value = { 'corpus' => 'Quran', 'book_id' => @other.id, 'version' => 5, 'effective_date' => Date.current + 3, 'book_brief_id' => 'BB-077' }[attr]
      refute brief.reload.update(attr => value), "#{attr} must be immutable"
    end
    refute @book.destroy
    assert_raises(ActiveRecord::RecordNotDestroyed) { brief.destroy! }
  end

  test 'database constraints reject bad data even without validations' do
    brief = create_brief
    attrs = brief.attributes.except('id')
    assert_raises(ActiveRecord::StatementInvalid) { BookBrief.new(attrs.merge('book_brief_id' => 'BB-010', 'corpus' => 'Bible')).save!(validate: false) }
    assert_raises(ActiveRecord::StatementInvalid) { BookBrief.new(attrs.merge('book_brief_id' => 'BB-011', 'status' => 'bogus', 'active' => false)).save!(validate: false) }
    assert_raises(ActiveRecord::StatementInvalid) { BookBrief.new(attrs.merge('book_brief_id' => 'BB-012', 'book_id' => @other.id, 'active' => false, 'status' => 'active')).save!(validate: false) }
  end

  test 'the same book can have one active brief per corpus' do
    a = create_brief
    b = create_brief(corpus: 'Greek OT/LXX')
    assert_equal %w[BB-001 BB-002], [a.book_brief_id, b.book_brief_id]
    assert_equal 2, BookBrief.where(book_id: @book.id, active: true).count
  end
end
