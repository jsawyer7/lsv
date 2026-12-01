class CreateBookBriefs < ActiveRecord::Migration[7.0]
  # Versioned literary / historical / structural summaries of a book (no theology).
  # The Book Owner reads the active brief before writing a context note.
  #   - book_brief_id (BB-001) is stable across versions; each edit inserts a new row
  #     with the next version, and the previous row's active flag is set to false.
  #   - Rows are never deleted.
  def change
    create_table :book_briefs do |t|
      t.string :book_brief_id, null: false, limit: 20
      t.references :book, null: false, foreign_key: true, index: false
      t.string :corpus, null: false
      t.text :brief_text, null: false
      t.integer :version, null: false, default: 1
      t.boolean :active, null: false, default: false
      t.date :effective_date, null: false
      t.string :status, null: false, default: 'draft'
      t.references :updated_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end

    add_index :book_briefs, %i[book_brief_id version], unique: true
    add_index :book_briefs, %i[active book_id corpus]
    # At most one active version per brief, and per book and corpus.
    add_index :book_briefs, :book_brief_id, unique: true, where: 'active', name: 'index_book_briefs_one_active_per_brief'
    add_index :book_briefs, %i[book_id corpus], unique: true, where: 'active', name: 'index_book_briefs_one_active_per_book_corpus'

    add_check_constraint :book_briefs, "status IN ('active', 'retired', 'draft')", name: 'book_briefs_status_check'
    add_check_constraint :book_briefs, "corpus IN ('Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran')", name: 'book_briefs_corpus_check'
    add_check_constraint :book_briefs, "active = (status = 'active')", name: 'book_briefs_active_matches_status_check'
    add_check_constraint :book_briefs, 'version >= 1', name: 'book_briefs_version_check'
  end
end
