require Rails.root.join('lib/append_only_table')

class CreateDecisionTrails < ActiveRecord::Migration[7.0]
  # Every bot's output per round of a Translation Run, so any verse can be audited end to end.
  # Append-only: a database trigger rejects UPDATE, DELETE and TRUNCATE. No verse text is
  # stored here (it lives in text_contents).
  def up
    create_table :decision_trails do |t|
      t.string :decision_id, null: false, limit: 20
      t.references :translation_run, null: false, foreign_key: { on_delete: :restrict }, index: false
      t.string :bot_name, null: false
      t.integer :round_number, null: false
      t.string :output_type, null: false
      t.text :output_text, null: false
      t.string :rule_ids_cited, array: true, null: false, default: []
      t.string :confidence
      t.datetime :created_at, null: false, default: -> { 'now()' }
    end

    add_index :decision_trails, :decision_id, unique: true
    add_index :decision_trails, %i[translation_run_id round_number bot_name], name: 'index_decision_trails_on_run_round_bot'
    add_index :decision_trails, :bot_name

    add_check_constraint :decision_trails, "bot_name IN ('Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge')", name: 'decision_trails_bot_name_check'
    add_check_constraint :decision_trails,
                         "output_type IN ('word_file', 'context_note', 'draft', 'review', 'ruling', 'escalation')",
                         name: 'decision_trails_output_type_check'
    add_check_constraint :decision_trails, "confidence IS NULL OR confidence IN ('high', 'medium', 'low')", name: 'decision_trails_confidence_check'
    add_check_constraint :decision_trails, "decision_id ~ '^DT-[0-9]{3,}$'", name: 'decision_trails_id_format_check'
    add_check_constraint :decision_trails, 'round_number >= 1', name: 'decision_trails_round_check'
    add_check_constraint :decision_trails, "btrim(output_text) <> ''", name: 'decision_trails_output_text_check'

    AppendOnlyTable.install!(:decision_trails)

    # Which bot a connection speaks as: the Decision Trail records this name, never one the bot supplies.
    add_column :grok_bot_connections, :bot_name, :string
    add_check_constraint :grok_bot_connections,
                         "bot_name IS NULL OR bot_name IN ('Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge')",
                         name: 'grok_bot_connections_bot_name_check'
  end

  def down
    remove_check_constraint :grok_bot_connections, name: 'grok_bot_connections_bot_name_check'
    remove_column :grok_bot_connections, :bot_name
    AppendOnlyTable.uninstall!(:decision_trails)
    drop_table :decision_trails
  end
end
