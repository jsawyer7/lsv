class CreateCorpusSources < ActiveRecord::Migration[7.0]
  # Binds each corpus to the source editions it may use, so bots cannot mix corpora.
  #   - corpus_sources_id (CS-001) is stable across versions; each update inserts a
  #     new row with the next version and the previous row's active flag becomes false.
  #   - Rows are never deleted.
  def change
    create_table :corpus_sources do |t|
      t.string :corpus_sources_id, null: false, limit: 20
      t.string :corpus, null: false
      t.references :source, null: false, foreign_key: true, index: true
      t.integer :version, null: false, default: 1
      t.boolean :active, null: false, default: false
      t.date :effective_date, null: false
      t.string :status, null: false, default: 'draft'
      t.references :updated_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end

    add_index :corpus_sources, %i[corpus_sources_id version], unique: true
    add_index :corpus_sources, %i[active corpus]
    # One active version per binding, and an edition is bound to a corpus at most once.
    add_index :corpus_sources, :corpus_sources_id, unique: true, where: 'active', name: 'index_corpus_sources_one_active_per_id'
    add_index :corpus_sources, %i[corpus source_id], unique: true, where: 'active', name: 'index_corpus_sources_one_active_per_corpus_source'

    add_check_constraint :corpus_sources, "status IN ('active', 'retired', 'draft')", name: 'corpus_sources_status_check'
    add_check_constraint :corpus_sources, "corpus IN ('Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran')", name: 'corpus_sources_corpus_check'
    add_check_constraint :corpus_sources, "active = (status = 'active')", name: 'corpus_sources_active_matches_status_check'
    add_check_constraint :corpus_sources, 'version >= 1', name: 'corpus_sources_version_check'
  end
end
