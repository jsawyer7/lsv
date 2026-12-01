class ReshapeTranslationRuns < ActiveRecord::Migration[7.0]
  # Brings translation_runs to the Translation Runs spec: run_id -> translation_run_id, run types
  # (original / challenge with parent_run_id), corpus, the verse (text_content_id) and source it
  # translates, the 7-state status, current_round (max 2 before escalation), assigned bots,
  # per-bot token counts and timestamps. No verse text is stored here.
  # The previous minimal table had no required columns for these, so it must still be empty.
  STATUSES = %w[queued in_progress rules_review judge_review escalated approved rejected].freeze
  CORPORA = ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran'].freeze
  BOTS = ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge', 'Manager'].freeze

  def up
    rows = select_value('SELECT COUNT(*) FROM translation_runs').to_i
    raise "translation_runs has #{rows} rows; they cannot be mapped to the new required columns. Clear them first." if rows.positive?

    remove_check_constraint :translation_runs, name: 'translation_runs_status_check'
    remove_check_constraint :translation_runs, name: 'translation_runs_id_format_check'
    rename_column :translation_runs, :run_id, :translation_run_id

    change_column_default :translation_runs, :status, from: 'open', to: 'queued'
    add_column :translation_runs, :run_type, :string, null: false, default: 'original'
    add_reference :translation_runs, :parent_run, foreign_key: { to_table: :translation_runs, on_delete: :restrict }, index: true
    add_column :translation_runs, :corpus, :string, null: false
    add_reference :translation_runs, :text_content, type: :uuid, null: false, foreign_key: { on_delete: :restrict }, index: true
    add_reference :translation_runs, :source, null: false, foreign_key: { on_delete: :restrict }, index: true
    add_column :translation_runs, :current_round, :integer, null: false, default: 1
    add_column :translation_runs, :assigned_bots, :string, array: true, null: false, default: []
    add_column :translation_runs, :token_counts, :jsonb, null: false, default: {}
    add_column :translation_runs, :started_at, :datetime
    add_column :translation_runs, :completed_at, :datetime
    add_index :translation_runs, :status

    add_check_constraint :translation_runs, "translation_run_id ~ '^TR-[0-9]{3,}$'", name: 'translation_runs_id_format_check'
    add_check_constraint :translation_runs, "status IN (#{STATUSES.map { |s| "'#{s}'" }.join(', ')})", name: 'translation_runs_status_check'
    add_check_constraint :translation_runs, "run_type IN ('original', 'challenge')", name: 'translation_runs_run_type_check'
    add_check_constraint :translation_runs, "corpus IN (#{CORPORA.map { |c| "'#{c}'" }.join(', ')})", name: 'translation_runs_corpus_check'
    add_check_constraint :translation_runs, "(run_type = 'challenge') = (parent_run_id IS NOT NULL)", name: 'translation_runs_parent_matches_type_check'
    add_check_constraint :translation_runs, 'parent_run_id IS NULL OR parent_run_id <> id', name: 'translation_runs_not_own_parent_check'
    add_check_constraint :translation_runs, 'current_round BETWEEN 1 AND 2', name: 'translation_runs_current_round_check'
    add_check_constraint :translation_runs, "jsonb_typeof(token_counts) = 'object'", name: 'translation_runs_token_counts_check'
    add_check_constraint :translation_runs, "assigned_bots <@ ARRAY[#{BOTS.map { |b| "'#{b}'" }.join(', ')}]::varchar[]", name: 'translation_runs_assigned_bots_check'

    # Manager is a bot a connection can speak as (it is not a Decision Trail author).
    remove_check_constraint :grok_bot_connections, name: 'grok_bot_connections_bot_name_check'
    add_check_constraint :grok_bot_connections,
                         "bot_name IS NULL OR bot_name IN (#{BOTS.map { |b| "'#{b}'" }.join(', ')})",
                         name: 'grok_bot_connections_bot_name_check'
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
