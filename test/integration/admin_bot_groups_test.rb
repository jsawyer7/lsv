require 'test_helper'

class AdminBotGroupsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  setup do
    @admin = User.create!(email: 'admin@example.com', password: 'password123', confirmed_at: Time.current)
    @admin.update_columns(role: User.roles[:admin])
    @user = User.create!(email: 'user@example.com', password: 'password123', confirmed_at: Time.current)
  end

  def group(**a)
    BotGroup.create!({ code: 'RL', name: 'Rules Bots', role: 'Rules Checker', scopes: %w[governance decision_trail] }.merge(a))
  end

  test 'the index shows an empty state, then the groups with their role, scopes and member count' do
    sign_in @admin
    get admin_bot_groups_path
    assert_response :success
    assert_includes response.body, 'There are no Bot Groups yet'
    assert_select "a[href='#{new_admin_bot_group_path}']", minimum: 1
    g = group
    GrokBotConnection.create!(name: 'RL - Team #1', bot_group: g)
    GrokBotConnection.create!(name: 'RL - Team #2', bot_group: g)
    get admin_bot_groups_path
    assert_response :success
    assert_select 'td .badge', text: 'RL'
    assert_select 'td', text: 'Rules Checker'
    assert_select 'td .badge', text: 'Governance'
    assert_select 'td .badge', text: 'Decision Trail'
    assert_select 'td', text: '2'
  end

  test 'the Bot Groups link is in the sidebar and the Grok Bot pages link to each other' do
    sign_in @admin
    get admin_bot_groups_path
    assert_select "li.menu-item.active a[href='#{admin_bot_groups_path}']"
    assert_select "a[href='#{admin_grok_bot_connections_path}']"
    get admin_grok_bot_connections_path
    assert_select "a[href='#{admin_bot_groups_path}']", minimum: 1
  end

  test 'an admin creates a group (the code is upper-cased, blanks dropped) and the new form renders' do
    sign_in @admin
    get new_admin_bot_group_path
    assert_response :success
    assert_select 'input[name="bot_group[code]"]'
    assert_select 'select[name="bot_group[role]"] option', text: 'Judge'
    assert_select 'input[type=checkbox][name="bot_group[scopes][]"][value=governance]'
    post admin_bot_groups_path, params: { bot_group: { code: 'rl', name: 'Rules Bots', description: 'The rules team', role: 'Rules Checker', scopes: ['', 'governance', 'decision_trail_write'] } }
    g = BotGroup.find_by!(code: 'RL')
    assert_redirected_to admin_bot_group_path(g)
    assert_equal ['Rules Bots', 'Rules Checker', %w[governance decision_trail_write]], [g.name, g.role, g.scopes]
  end

  test 'a bad group is refused with its errors and nothing is saved' do
    sign_in @admin
    [{ code: 'R', name: 'x' }, { code: 'RL', name: '' }, { code: 'RL', name: 'x', scopes: ['decision_trail_write'] },
     { code: 'JD', name: 'x', role: 'Judge', scopes: ['users'] }, { code: 'RL', name: 'x', role: 'Wizard' }].each do |p|
      assert_no_difference -> { BotGroup.count } do
        post admin_bot_groups_path, params: { bot_group: p }
      end
      assert_response :success # the form is shown again, with the errors
      assert_select '.inline-errors, .errors, .invalid-feedback, p.inline-errors, li.error', minimum: 1, message: p.inspect
    end
    group
    assert_no_difference -> { BotGroup.count } do
      post admin_bot_groups_path, params: { bot_group: { code: 'RL', name: 'Duplicate' } }
    end
    assert_match(/taken/, response.body)
  end

  test 'editing a group changes what its connections can do, and the show page lists its tools and members' do
    sign_in @admin
    g = group
    member = GrokBotConnection.create!(name: 'RL - Team #1', bot_group: g)
    get admin_bot_group_path(g)
    assert_response :success
    assert_includes response.body, 'RL - Team #1'
    assert_includes response.body, 'list_rules'
    refute_includes response.body, 'record_decision'
    get edit_admin_bot_group_path(g)
    assert_response :success
    put admin_bot_group_path(g), params: { bot_group: { name: 'Rules Bots', role: 'Rules Checker', scopes: ['', 'decision_trail', 'decision_trail_write'] } }
    assert_redirected_to admin_bot_group_path(g)
    assert_equal %w[decision_trail decision_trail_write], g.reload.scopes
    assert_equal %w[get_decision list_decisions record_decision], LsvMcp::Server.tools_for(GrokBotConnection.find(member.id)).map(&:tool_name).sort
    get admin_bot_group_path(g)
    assert_includes response.body, 'record_decision'
    # the code can be changed, but not to something invalid; a refused edit leaves the group as it was
    put admin_bot_group_path(g), params: { bot_group: { role: 'Wizard' } }
    assert_response :success # the form is shown again, with the error
    assert_equal 'Rules Checker', g.reload.role
  end

  test 'a group with connections cannot be deleted; an empty one can' do
    sign_in @admin
    g = group
    c = GrokBotConnection.create!(name: 'RL - Team #1', bot_group: g)
    assert_no_difference -> { BotGroup.count } do
      delete admin_bot_group_path(g)
    end
    assert BotGroup.exists?(g.id)
    assert_equal g, c.reload.bot_group
    c.destroy!
    assert_difference -> { BotGroup.count }, -1 do
      delete admin_bot_group_path(g)
    end
  end

  test 'non-admins and visitors cannot manage groups' do
    g = group
    sign_in @user
    post admin_bot_groups_path, params: { bot_group: { code: 'TR', name: 'Sneaky', role: 'Translator' } }
    put admin_bot_group_path(g), params: { bot_group: { scopes: ['claims'] } }
    delete admin_bot_group_path(g)
    get admin_bot_groups_path
    refute_includes response.body, 'Rules Bots'
    assert_equal [1, %w[governance decision_trail]], [BotGroup.count, g.reload.scopes]
    sign_out @user
    post admin_bot_groups_path, params: { bot_group: { code: 'TR', name: 'Sneaky' } }
    assert_equal 1, BotGroup.count
  end

  test 'the connection form offers the groups, and a connection saved with a group inherits it' do
    sign_in @admin
    g = group
    get new_admin_grok_bot_connection_path
    assert_response :success
    assert_select 'select[name="grok_bot_connection[bot_group_id]"] option', text: 'RL - Rules Bots'
    assert_select 'select[name="grok_bot_connection[bot_group_id]"] option', text: /none/
    post admin_grok_bot_connections_path, params: {
      grok_bot_connection: { name: 'RL - Rules Bot Team #1', bot_group_id: g.id, enabled: '1', scopes: ['', 'claims'], bot_name: 'Judge' }
    }
    assert_response :success
    c = GrokBotConnection.find_by!(name: 'RL - Rules Bot Team #1')
    assert_equal [g, [], nil, 'Rules Checker'], [c.bot_group, c.scopes, c.bot_name, c.acting_as]
    token = response.body[/value="(lsv_[^"]+)"/, 1]
    assert_equal c, GrokBotConnection.authenticate(token)
    get admin_grok_bot_connection_path(c)
    assert_response :success
    assert_includes response.body, 'RL - Rules Bots'
    assert_includes response.body, 'inherited from the group'
    assert_includes response.body, 'list_rules'
    get admin_grok_bot_connections_path
    assert_select 'td .badge', text: 'RL'
    assert_select 'td .badge', text: 'Governance'
    get edit_admin_grok_bot_connection_path(c)
    assert_response :success
    assert_select 'select[name="grok_bot_connection[bot_group_id]"] option[selected]', text: 'RL - Rules Bots'
  end

  test 'moving a connection out of its group leaves it with no access until scopes are set' do
    sign_in @admin
    g = group
    c = GrokBotConnection.create!(name: 'RL - Team #1', bot_group: g)
    put admin_grok_bot_connection_path(c), params: { grok_bot_connection: { bot_group_id: '' } }
    c.reload
    assert_equal [nil, [], nil], [c.bot_group, c.effective_scopes, c.acting_as]
    put admin_grok_bot_connection_path(c), params: { grok_bot_connection: { scopes: ['', 'scripture'], bot_name: 'Judge' } }
    assert_equal [%w[scripture], 'Judge'], [c.reload.scopes, c.acting_as]
  end

  test 'the form lists READ boxes before WRITE boxes, and has no Manager-only restriction' do
    sign_in @admin
    get new_admin_bot_group_path
    labels = css_select('input[type=checkbox][name="bot_group[scopes][]"]').map { |i| i['value'] }
    reads = labels.take_while { |v| !GrokBotConnection::WRITE_SCOPES.include?(v) }
    assert_equal GrokBotConnection::SCOPES.keys - GrokBotConnection::WRITE_SCOPES, reads
    assert_equal GrokBotConnection::WRITE_SCOPES.sort, (labels - reads).sort
    assert_includes response.body, 'READ: Translation Runs'
    assert_includes response.body, 'WRITE: Translation Runs Write'
    assert_includes response.body, 'WRITE: Verse Write'
    refute_includes response.body, 'Manager role only'
    refute_includes response.body, 'managerOnly'
    assert_select 'input[type=checkbox][value=verse_write]:not([disabled])'
  end

  test 'any role may hold the run outcome and verse write boxes (the admin decides); a refused save shows its reason' do
    sign_in @admin
    post admin_bot_groups_path, params: { bot_group: { code: 'TRNS', name: 'x', role: 'Book Owner', scopes: %w[governance translation_runs_write verse_write] } }
    assert_redirected_to admin_bot_group_path(BotGroup.find_by!(code: 'TRNS'))
    assert_equal %w[governance translation_runs_write verse_write], BotGroup.find_by!(code: 'TRNS').scopes
    post admin_bot_groups_path, params: { bot_group: { code: 'WR', name: 'x', scopes: %w[decision_trail_write] } }
    assert_response :success
    assert_select 'ul.errors li', text: /Role must be set for access that can write to the Decision Trail/
    assert_nil BotGroup.find_by(code: 'WR')
  end

  test 'the connection form uses the same READ then WRITE list' do
    sign_in @admin
    get new_admin_grok_bot_connection_path
    assert_includes response.body, 'READ: Governance'
    assert_includes response.body, 'WRITE: Decision Trail Write'
  end
end
