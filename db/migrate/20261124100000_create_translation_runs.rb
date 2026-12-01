class CreateTranslationRuns < ActiveRecord::Migration[7.0]
  # A Translation Run groups the bots' outputs for one piece of translation work
  # (see decision_trails). Minimal for now: a stable ID (TR-001), a status, and notes.
  def change
    create_table :translation_runs do |t|
      t.string :run_id, null: false, limit: 20
      t.string :status, null: false, default: 'open'
      t.text :notes
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end
    add_index :translation_runs, :run_id, unique: true
    add_check_constraint :translation_runs, "status IN ('open', 'completed', 'escalated', 'cancelled')", name: 'translation_runs_status_check'
    add_check_constraint :translation_runs, "run_id ~ '^TR-[0-9]{3,}$'", name: 'translation_runs_id_format_check'
  end
end
