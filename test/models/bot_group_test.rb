require 'test_helper'

class BotGroupTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  def group(**a)
    BotGroup.create!({ code: 'RL', name: 'Rules Bots', role: 'Rules Checker', scopes: %w[governance] }.merge(a))
  end

  test 'creates a group and normalises the code, role and scopes' do
    g = group(code: '  rl ', role: '', scopes: ['', 'governance', 'governance', 'scripture'])
    assert_equal ['RL', nil, %w[governance scripture]], g.values_at(:code, :role, :scopes)
    assert_equal 'RL - Rules Bots', g.label
    assert g.scope?(:governance)
    refute g.scope?('claims')
  end

  test 'the code is 2-10 capital letters or digits starting with a letter, and unique' do
    %w[R 1RL RL-1 RL_1 TOOLONGCODE1 r!].each do |bad|
      refute BotGroup.new(code: bad, name: 'X').valid?, bad
    end
    refute BotGroup.new(code: '', name: 'X').valid?
    %w[RL R2 AB12 ABCDEFGHIJ].each_with_index { |ok, i| assert BotGroup.new(code: ok, name: "G#{i}").valid?, ok }
    group
    dup = BotGroup.new(code: 'rl', name: 'Again')
    refute dup.valid?
    assert_match(/taken/, dup.errors[:code].join)
  end

  test 'the database enforces the code format, the role list and a unique code' do
    group
    assert_db_rejects { BotGroup.connection.execute("INSERT INTO bot_groups (code, name, scopes, created_at, updated_at) VALUES ('rl', 'x', '{}', now(), now())") }
    assert_db_rejects { BotGroup.connection.execute("INSERT INTO bot_groups (code, name, scopes, created_at, updated_at) VALUES ('RL', 'x', '{}', now(), now())") }
    assert_db_rejects { BotGroup.connection.execute("INSERT INTO bot_groups (code, name, role, scopes, created_at, updated_at) VALUES ('ZZ', 'x', 'Wizard', '{}', now(), now())") }
  end

  test 'a name is required (max 100) and the role must be a known one' do
    refute BotGroup.new(code: 'RL', name: '').valid?
    refute BotGroup.new(code: 'RL', name: 'x' * 101).valid?
    refute BotGroup.new(code: 'RL', name: 'X', role: 'Wizard').valid?
    BotGroup.new(code: 'RL', name: 'X', role: nil).tap { |g| assert g.valid? }
  end

  test 'scopes must be known ones' do
    g = BotGroup.new(code: 'RL', name: 'X', scopes: %w[users])
    refute g.valid?
    assert_match(/unknown values: users/, g.errors[:scopes].join)
  end

  test 'a group that can write needs a role, and the Manager-only scopes need the Manager role' do
    refute BotGroup.new(code: 'RL', name: 'X', scopes: %w[decision_trail_write]).valid?
    assert BotGroup.new(code: 'RL', name: 'X', role: 'Translator', scopes: %w[decision_trail_write]).valid?
    %w[translation_runs_write verse_write].each do |scope|
      bad = BotGroup.new(code: 'JD', name: 'X', role: 'Judge', scopes: [scope])
      refute bad.valid?, scope
      assert_match(/must be Manager/, bad.errors[:role].join)
      assert BotGroup.new(code: 'MG', name: 'X', role: 'Manager', scopes: [scope]).valid?, scope
      none = BotGroup.new(code: 'NR', name: 'X', scopes: [scope])
      refute none.valid?, "#{scope} without a role"
    end
    # changing a saved group's role to one that cannot hold its scopes is refused too
    manager = BotGroup.create!(code: 'MG', name: 'Managers', role: 'Manager', scopes: %w[verse_write])
    refute manager.update(role: 'Judge')
    assert_equal 'Manager', manager.reload.role
  end

  test 'a group with connections cannot be deleted, by the model or by the database' do
    g = group
    c = GrokBotConnection.create!(name: 'RL - Team #1', bot_group: g)
    refute g.destroy
    assert_match(/Cannot delete record because dependent grok bot connections exist/i, g.errors.full_messages.to_sentence)
    assert_db_rejects { BotGroup.where(id: g.id).delete_all }
    assert BotGroup.exists?(g.id)
    c.destroy!
    assert g.reload.destroy
  end
end
