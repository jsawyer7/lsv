require 'test_helper'

class GrokBotConnectionTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test 'issues a token on create and stores only its digest' do
    connection = GrokBotConnection.create!(name: 'Bot', scopes: %w[scripture])
    token = connection.plain_token

    assert_match(/\Alsv_[1-9A-HJ-NP-Za-km-z]{40}\z/, token)
    assert_equal OpenSSL::Digest::SHA256.hexdigest(token), connection.token_digest
    assert_equal token.first(12), connection.token_prefix
    refute_includes GrokBotConnection.connection.select_rows('SELECT * FROM grok_bot_connections').flatten.map(&:to_s), token
    assert_nil GrokBotConnection.find(connection.id).plain_token
  end

  test 'authenticates only an enabled connection with the exact token' do
    connection = GrokBotConnection.create!(name: 'Bot')
    token = connection.plain_token

    assert_equal connection, GrokBotConnection.authenticate(token)
    assert_nil GrokBotConnection.authenticate("#{token}x")
    assert_nil GrokBotConnection.authenticate(token.delete_prefix('lsv_'))
    assert_nil GrokBotConnection.authenticate('')
    assert_nil GrokBotConnection.authenticate(nil)

    connection.update!(enabled: false)
    assert_nil GrokBotConnection.authenticate(token)
  end

  test 'regenerating the token revokes the old one' do
    connection = GrokBotConnection.create!(name: 'Bot')
    old_token = connection.plain_token
    new_token = connection.regenerate_token!

    refute_equal old_token, new_token
    assert_nil GrokBotConnection.authenticate(old_token)
    assert_equal connection, GrokBotConnection.authenticate(new_token)
  end

  test 'accepts only known scopes and drops blanks from the form' do
    connection = GrokBotConnection.create!(name: 'Bot', scopes: ['', 'claims', 'claims', 'dictionary'])
    assert_equal %w[claims dictionary], connection.scopes
    assert connection.scope?(:claims)
    refute connection.scope?('scripture')

    invalid = GrokBotConnection.new(name: 'Bot', scopes: %w[users])
    refute invalid.valid?
    assert_match(/unknown values: users/, invalid.errors[:scopes].join)
  end

  test 'deleting a connection deletes its call log' do
    connection = GrokBotConnection.create!(name: 'Bot')
    connection.tool_calls.create!(tool_name: 'list_sources', status: 'ok', duration_ms: 1)
    connection.destroy!
    assert_equal 0, GrokBotToolCall.count
  end

  # ---- bot groups: permissions come from the group --------------------------------------------

  def group(**a)
    BotGroup.create!({ code: 'RL', name: 'Rules Bots', role: 'Rules Checker', scopes: %w[governance decision_trail decision_trail_write] }.merge(a))
  end

  test 'a connection in a group inherits its scopes and role' do
    g = group
    c = GrokBotConnection.create!(name: 'RL - Rules Bot Team #1', bot_group: g)
    assert_equal %w[governance decision_trail decision_trail_write], c.effective_scopes
    assert_equal 'Rules Checker', c.acting_as
    assert c.scope?('governance')
    assert c.scope?(:decision_trail_write)
    refute c.scope?('scripture')
    assert_equal %w[get_corpus_sources get_decision get_rule get_workflow_rule list_decisions list_rules list_workflow_rules record_decision],
                 LsvMcp::Server.tools_for(c).map(&:tool_name).sort
  end

  test 'in a group the connection\'s own scopes and bot name are cleared, so they can never revive' do
    g = group
    c = GrokBotConnection.create!(name: 'Bot', bot_group: g, scopes: %w[claims], bot_name: 'Judge')
    assert_equal [[], nil], [c.scopes, c.bot_name]
    refute c.scope?('claims')
    assert_equal 'Rules Checker', c.acting_as
    c.update!(bot_group: nil)
    assert_equal [[], nil, nil], [c.effective_scopes, c.acting_as, c.bot_group], 'leaving the group starts from no access'
    refute c.scope?('governance')
    assert_empty LsvMcp::Server.tools_for(c)
  end

  test 'changing the group changes every member at once, with no stale copy on the connection' do
    g = group
    a = GrokBotConnection.create!(name: 'RL - Team #1', bot_group: g)
    b = GrokBotConnection.create!(name: 'RL - Team #2', bot_group: g)
    g.update!(scopes: %w[scripture], role: nil)
    [a, b].each do |c|
      fresh = GrokBotConnection.find(c.id)
      assert_equal [%w[scripture], nil], [fresh.effective_scopes, fresh.acting_as]
      refute fresh.scope?('governance')
    end
    # the token still authenticates and now reaches only what the group allows
    assert_equal a, GrokBotConnection.authenticate(a.plain_token)
  end

  test 'a connection without a group keeps its own scopes and role, as before' do
    c = GrokBotConnection.create!(name: 'Solo', bot_name: 'Judge', scopes: %w[decision_trail decision_trail_write])
    assert_equal [%w[decision_trail decision_trail_write], 'Judge', nil], [c.effective_scopes, c.acting_as, c.bot_group]
    assert c.scope?('decision_trail_write')
    assert_nil GrokBotConnection.new(name: 'x').acting_as
  end

  test 'on its own a connection needs a role to write to the Decision Trail; the run outcome and verse writes need none' do
    nameless = GrokBotConnection.new(name: 'X', scopes: %w[decision_trail_write])
    refute nameless.valid?
    assert_match(/Bot name must be set/, nameless.errors.full_messages.to_sentence)
    %w[translation_runs_write verse_write].each do |scope|
      assert GrokBotConnection.new(name: 'J', bot_name: 'Judge', scopes: [scope]).valid?, scope
      assert GrokBotConnection.new(name: 'M', bot_name: 'Manager', scopes: [scope]).valid?, scope
      assert GrokBotConnection.new(name: 'N', scopes: [scope]).valid?, "#{scope} without a role"
    end
    assert GrokBotConnection.new(name: 'T', bot_name: 'Translator', scopes: %w[decision_trail_write]).valid?
    refute GrokBotConnection.new(name: 'W', bot_name: 'Wizard').valid?
  end

  test 'a connection in a group whose role cannot write is still valid when it only reads' do
    reader = group(code: 'RD', name: 'Readers', role: nil, scopes: %w[governance translation_runs])
    c = GrokBotConnection.new(name: 'RD - Reader', bot_group: reader)
    assert c.valid?, c.errors.full_messages.to_sentence
    assert_nil c.acting_as
    # a legacy row that somehow has a writing group with no role is refused on save
    reader.update_columns(scopes: %w[decision_trail_write])
    refute c.valid?
    assert_match(/must be set/, c.errors.full_messages.to_sentence)
  end

  test 'the database stops a group from being deleted while a connection uses it' do
    g = group
    GrokBotConnection.create!(name: 'RL - Team #1', bot_group: g)
    assert_db_rejects { BotGroup.connection.execute("DELETE FROM bot_groups WHERE id = #{g.id}") }
  end

  test 'the connection name is free text up to 100 characters and carries no permission' do
    ['RL - Rules Bot Team #1', 'anything at all', 'ñandú 🤖', 'x' * 100].each { |n| assert GrokBotConnection.new(name: n).valid?, n }
    refute GrokBotConnection.new(name: 'x' * 101).valid?
    refute GrokBotConnection.new(name: '').valid?
    assert_empty GrokBotConnection.create!(name: 'RL - Rules Bot Team #1').effective_scopes
  end
end
