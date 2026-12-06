class CreateBotGroups < ActiveRecord::Migration[7.0]
  # A bot group is a team's shared permission set, named by a short code (RL, TR, JD ...). Every
  # connection that belongs to the group inherits its scopes and its role, so "RL - Rules Bot Team #1"
  # and "RL - Rules Bot Team #2" are two connections (two tokens, two free-text names) with one set of
  # permissions. A connection with no group keeps its own scopes and bot_name, as before.
  ROLES = ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge', 'Manager'].freeze

  def change
    create_table :bot_groups do |t|
      t.string :code, null: false, limit: 10
      t.string :name, null: false, limit: 100
      t.text :description
      t.string :role
      t.string :scopes, array: true, null: false, default: []
      t.timestamps
    end
    add_index :bot_groups, :code, unique: true
    add_check_constraint :bot_groups, "code ~ '^[A-Z][A-Z0-9]{1,9}$'", name: 'bot_groups_code_check'
    add_check_constraint :bot_groups, "role IS NULL OR role IN (#{ROLES.map { |r| "'#{r}'" }.join(', ')})", name: 'bot_groups_role_check'

    add_reference :grok_bot_connections, :bot_group, foreign_key: { on_delete: :restrict }, index: true
  end
end
