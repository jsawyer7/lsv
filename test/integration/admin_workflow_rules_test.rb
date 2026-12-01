require 'test_helper'

class AdminWorkflowRulesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  setup do
    @admin = User.create!(email: 'admin@example.com', password: 'password123', confirmed_at: Time.current)
    @admin.update_columns(role: User.roles[:admin])
    @user = User.create!(email: 'user@example.com', password: 'password123', confirmed_at: Time.current)
  end

  def params(**o)
    { workflow_rule: { category: 'routing', applies_to: 'Judge', corpus_scope: 'all', rule_id: '', rule_text: 'Route it.',
                       effective_date: Date.current, status: 'active' }.merge(o) }
  end

  def rule
    WorkflowRule.publish_new!(category: 'routing', applies_to: 'Judge', corpus_scope: 'all', rule_text: 'Route it.', effective_date: Date.current, status: 'active')
  end

  test 'Governance lists Rules, Workflow Rules, Corpus Sources in that order, apart from Data Tables' do
    sign_in @admin
    get admin_workflow_rules_path
    assert_response :success
    gov = css_select('li.menu-item').find { |li| li.at_css('a.menu-toggle div')&.text == 'Governance' }
    assert_equal ['Rules', 'Workflow Rules', 'Corpus Sources'], gov.css('ul.menu-sub a div').map(&:text)
    assert_includes gov['class'], 'open'
    assert_select "li.menu-item.active a[href='#{admin_workflow_rules_path}']"
    data = css_select('li.menu-item').find { |li| li.at_css('a.menu-toggle div')&.text == 'Data Tables' }
    assert_empty data.css('ul.menu-sub a').select { |a| a.text.strip.include?('Rules') }
  end

  test 'an admin creates, revises and retires a workflow rule' do
    sign_in @admin
    get new_admin_workflow_rule_path
    assert_response :success
    post admin_workflow_rules_path, params: params
    r = WorkflowRule.find_by!(rule_id: 'WR-001')
    assert_redirected_to admin_workflow_rule_path(r)
    assert_equal @admin, r.updated_by
    post admin_workflow_rules_path, params: params(rule_id: 'WR-014', category: 'manager_behavior', applies_to: 'Manager')
    assert_equal 'manager_behavior', WorkflowRule.find_by!(rule_id: 'WR-014').category

    get edit_admin_workflow_rule_path(r)
    assert_response :success
    put admin_workflow_rule_path(r), params: params(rule_text: 'Route it better.', applies_to: 'Manager', category: 'escalation', corpus_scope: 'Quran')
    cur = WorkflowRule.active_for('WR-001')
    assert_equal [2, 'routing', 'all', 'Manager', 'Route it better.'], [cur.version, cur.category, cur.corpus_scope, cur.applies_to, cur.rule_text]
    refute r.reload.active?
    get admin_workflow_rules_path
    assert_response :success
    get admin_workflow_rule_path(cur)
    assert_response :success
    assert_match 'Version history', response.body
    put retire_admin_workflow_rule_path(cur)
    assert_nil WorkflowRule.active_for('WR-001')
  end

  test 'invalid input re-renders the form and writes nothing' do
    sign_in @admin
    [params(category: 'nope'), params(corpus_scope: 'Bible'), params(applies_to: ' '), params(rule_text: ''), params(rule_id: 'X-1')].each do |p|
      assert_no_difference -> { WorkflowRule.count } do
        post admin_workflow_rules_path, params: p
      end
      assert_response :unprocessable_entity
    end
  end

  test 'old version revisions refused, no delete route' do
    sign_in @admin
    v1 = rule
    v1.publish_version!(rule_text: 'y', effective_date: Date.current, status: 'active')
    put admin_workflow_rule_path(v1), params: params
    assert_equal 2, WorkflowRule.count
    assert_no_difference -> { WorkflowRule.count } do
      assert_raises(ActionController::RoutingError) { delete admin_workflow_rule_path(v1) }
    end
  end

  test 'a non-admin and a signed-out visitor cannot read or write' do
    r = rule
    sign_in @user
    post admin_workflow_rules_path, params: params
    put admin_workflow_rule_path(r), params: params(rule_text: 'hacked')
    put retire_admin_workflow_rule_path(r)
    assert_equal [1, true, 'Route it.'], [WorkflowRule.count, r.reload.active, r.rule_text]
    sign_out @user
    post admin_workflow_rules_path, params: params
    assert_equal 1, WorkflowRule.count
  end
end
