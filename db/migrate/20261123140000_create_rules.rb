class CreateRules < ActiveRecord::Migration[7.0]
  # Governance rules that control how translation work gets done. Each rule applies to
  # exactly one corpus; rules are never mixed across corpora.
  #   - rule_id (e.g. R-HEB-014) is stable across versions; each text change inserts a
  #     new row with the next version and the previous row's active flag becomes false.
  #   - Rows are never deleted.
  def change
    create_table :rules do |t|
      t.string :rule_id, null: false, limit: 30
      t.text :rule_text, null: false
      t.string :corpus_scope, null: false
      t.integer :version, null: false, default: 1
      t.boolean :active, null: false, default: false
      t.date :effective_date, null: false
      t.string :status, null: false, default: 'draft'
      t.references :updated_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end

    add_index :rules, %i[rule_id version], unique: true
    add_index :rules, %i[active corpus_scope]
    # One active version per rule.
    add_index :rules, :rule_id, unique: true, where: 'active', name: 'index_rules_one_active_per_rule_id'

    add_check_constraint :rules, "status IN ('active', 'retired', 'draft')", name: 'rules_status_check'
    add_check_constraint :rules, "corpus_scope IN ('Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran')", name: 'rules_corpus_scope_check'
    add_check_constraint :rules, "active = (status = 'active')", name: 'rules_active_matches_status_check'
    add_check_constraint :rules, 'version >= 1', name: 'rules_version_check'
    # The corpus code inside the id must match the corpus scope (R-HEB-… only for Hebrew OT, etc.).
    add_check_constraint :rules, <<~SQL.squish, name: 'rules_id_matches_corpus_check'
      (corpus_scope = 'Hebrew OT' AND rule_id ~ '^R-HEB-[0-9]{3,}$') OR
      (corpus_scope = 'Greek OT/LXX' AND rule_id ~ '^R-LXX-[0-9]{3,}$') OR
      (corpus_scope = 'Greek NT' AND rule_id ~ '^R-GNT-[0-9]{3,}$') OR
      (corpus_scope = 'Quran' AND rule_id ~ '^R-QUR-[0-9]{3,}$')
    SQL
  end
end
