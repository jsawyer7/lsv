class AddRecordedByToDecisionTrails < ActiveRecord::Migration[7.0]
  # With teams of bots, several connections can share one role (bot_name). recorded_by keeps the name of the
  # connection that wrote the row (e.g. "RL - Rules Bot Team #2"), set by the server, never by the bot.
  # NULL for rows written before this column existed.
  def up
    add_column :decision_trails, :recorded_by, :string, limit: 100
    add_check_constraint :decision_trails, "recorded_by IS NULL OR btrim(recorded_by) <> ''", name: 'decision_trails_recorded_by_check'
  end

  def down
    remove_check_constraint :decision_trails, name: 'decision_trails_recorded_by_check'
    remove_column :decision_trails, :recorded_by
  end
end
