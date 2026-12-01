require 'test_helper'

class AdminDecisionTrailTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  setup do
    @admin = User.create!(email: 'admin@example.com', password: 'password123', confirmed_at: Time.current)
    @admin.update_columns(role: User.roles[:admin])
    @user = User.create!(email: 'user@example.com', password: 'password123', confirmed_at: Time.current)
    @run = make_run(status: 'in_progress')
    @entry = DecisionTrail.create!(translation_run: @run, bot_name: 'Judge', round_number: 1, output_type: 'ruling', output_text: 'Ruling <b>text</b>.')
  end

  test 'Operations menu lists Translation Runs and Decision Trail, separate from Data Tables and Governance' do
    sign_in @admin
    get admin_decision_trails_path
    assert_response :success
    ops = css_select('li.menu-item').find { |li| li.at_css('a.menu-toggle div')&.text == 'Operations' }
    assert_equal ['Translation Runs', 'Decision Trail'], ops.css('ul.menu-sub a div').map(&:text)
    assert_includes ops['class'], 'open'
    %w[Governance Data\ Tables].each do |name|
      other = css_select('li.menu-item').find { |li| li.at_css('a.menu-toggle div')&.text == name }
      assert_empty other.css('ul.menu-sub a').select { |a| ['Translation Runs', 'Decision Trail'].include?(a.text.strip) }
    end
  end

  test 'admins can read the trail but there is no way to create, edit or delete a row' do
    sign_in @admin
    get admin_decision_trails_path
    assert_response :success
    assert_match @entry.decision_id, response.body
    get admin_decision_trail_path(@entry)
    assert_response :success
    assert_match 'Ruling &lt;b&gt;text&lt;/b&gt;.', response.body
    refute_match 'Ruling <b>text</b>.', response.body

    base = '/admin/decision_trails'
    assert_raises(ActionController::RoutingError, ActiveRecord::RecordNotFound) { get "#{base}/new" }
    assert_raises(ActionController::RoutingError) { post base, params: { decision_trail: { output_text: 'x' } } }
    assert_raises(ActionController::RoutingError) { get "#{base}/#{@entry.id}/edit" }
    assert_raises(ActionController::RoutingError) { put "#{base}/#{@entry.id}", params: { decision_trail: { output_text: 'x' } } }
    assert_raises(ActionController::RoutingError) { patch "#{base}/#{@entry.id}", params: { decision_trail: { output_text: 'x' } } }
    assert_raises(ActionController::RoutingError) { delete "#{base}/#{@entry.id}" }
    assert_equal ['Ruling <b>text</b>.', 1], [@entry.reload.output_text, DecisionTrail.count]
  end

  test 'filters work and non-admins and signed-out visitors see nothing' do
    sign_in @admin
    get admin_decision_trails_path, params: { q: { bot_name_eq: 'Lexicon' } }
    assert_response :success
    refute_match 'Ruling', response.body
    sign_out @admin
    get admin_decision_trails_path
    assert_response :redirect
    sign_in @user
    get admin_decision_trail_path(@entry)
    assert_response :redirect
    refute_match 'Ruling', response.body
  end

  test 'an admin assigns a bot to a Grok Bot connection; writers must have one' do
    sign_in @admin
    get new_admin_grok_bot_connection_path
    assert_response :success
    assert_select 'select#grok_bot_connection_bot_name option', count: GrokBotConnection::BOT_NAMES.size + 1
    assert_select 'input[value=decision_trail_write]'
    assert_no_difference -> { GrokBotConnection.count } do
      post admin_grok_bot_connections_path, params: { grok_bot_connection: { name: 'Writer', enabled: '1', bot_name: '', scopes: ['', 'decision_trail_write'] } }
    end
    post admin_grok_bot_connections_path, params: { grok_bot_connection: { name: 'Writer', enabled: '1', bot_name: 'Judge', scopes: ['', 'decision_trail', 'decision_trail_write'] } }
    conn = GrokBotConnection.find_by!(name: 'Writer')
    assert_equal ['Judge', %w[decision_trail decision_trail_write]], [conn.bot_name, conn.scopes]
    assert_no_difference -> { GrokBotConnection.count } do
      post admin_grok_bot_connections_path, params: { grok_bot_connection: { name: 'Bad', enabled: '1', bot_name: 'Wizard', scopes: [''] } }
    end
    get admin_grok_bot_connection_path(conn)
    assert_response :success
    assert_match 'Speaks as', response.body
  end
end
