class AddClientRequestIdToDecisionTrails < ActiveRecord::Migration[7.0]
  # A bot that retries a write (timeout, dropped connection) sends the same client_request_id, and gets the
  # row it already wrote instead of a duplicate. NULL is allowed (no id sent = no retry protection) and
  # Postgres treats NULLs as distinct, so unkeyed writes never collide.
  def up
    add_column :decision_trails, :client_request_id, :string, limit: 100
    add_check_constraint :decision_trails, "client_request_id IS NULL OR btrim(client_request_id) <> ''",
                         name: 'decision_trails_client_request_id_check'
    add_index :decision_trails, %i[translation_run_id bot_name round_number client_request_id],
              unique: true, name: 'index_decision_trails_on_run_bot_round_request'
  end

  def down
    remove_index :decision_trails, name: 'index_decision_trails_on_run_bot_round_request'
    remove_check_constraint :decision_trails, name: 'decision_trails_client_request_id_check'
    remove_column :decision_trails, :client_request_id
  end
end
