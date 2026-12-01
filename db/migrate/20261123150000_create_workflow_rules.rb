class CreateWorkflowRules < ActiveRecord::Migration[7.0]
  # Governance rules that define how the LSV bots work together: routing, communication
  # limits, Judge behavior, escalation and Manager behavior.
  #   - rule_id (WR-001) is stable across versions; each update inserts a new row with the
  #     next version and the previous row's active flag becomes false.
  #   - Rows are never deleted.
  def change
    create_table :workflow_rules do |t|
      t.string :rule_id, null: false, limit: 20
      t.text :rule_text, null: false
      t.string :category, null: false
      t.string :applies_to, null: false, limit: 100
      t.string :corpus_scope, null: false
      t.integer :version, null: false, default: 1
      t.boolean :active, null: false, default: false
      t.date :effective_date, null: false
      t.string :status, null: false, default: 'draft'
      t.references :updated_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end

    add_index :workflow_rules, %i[rule_id version], unique: true
    add_index :workflow_rules, %i[active category corpus_scope]
    # Serves: WHERE active = true AND (applies_to = ? OR applies_to = 'all')
    add_index :workflow_rules, :applies_to, where: 'active', name: 'index_workflow_rules_active_applies_to'
    add_index :workflow_rules, :rule_id, unique: true, where: 'active', name: 'index_workflow_rules_one_active_per_rule_id'

    add_check_constraint :workflow_rules, "status IN ('active', 'retired', 'draft')", name: 'workflow_rules_status_check'
    add_check_constraint :workflow_rules,
                         "category IN ('routing', 'communication_limit', 'judge_behavior', 'escalation', 'manager_behavior')",
                         name: 'workflow_rules_category_check'
    add_check_constraint :workflow_rules,
                         "corpus_scope IN ('Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran', 'all')",
                         name: 'workflow_rules_corpus_scope_check'
    add_check_constraint :workflow_rules, "btrim(applies_to) <> ''", name: 'workflow_rules_applies_to_check'
    add_check_constraint :workflow_rules, "rule_id ~ '^WR-[0-9]{3,}$'", name: 'workflow_rules_id_format_check'
    add_check_constraint :workflow_rules, "active = (status = 'active')", name: 'workflow_rules_active_matches_status_check'
    add_check_constraint :workflow_rules, 'version >= 1', name: 'workflow_rules_version_check'
  end
end
