require 'test_helper'

class AdminRulesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  setup do
    @admin = User.create!(email: 'admin@example.com', password: 'password123', confirmed_at: Time.current)
    @admin.update_columns(role: User.roles[:admin])
    @user = User.create!(email: 'user@example.com', password: 'password123', confirmed_at: Time.current)
  end

  def rule(**a)
    Rule.publish_new!({ corpus_scope: 'Hebrew OT', rule_text: 'Be literal.', effective_date: Date.current, status: 'active' }.merge(a))
  end

  test 'Governance is its own menu section, separate from Data Tables, with Rules before Corpus Sources' do
    sign_in @admin
    get admin_rules_path
    assert_response :success
    assert_select 'a.menu-toggle div', text: 'Governance'
    assert_select 'a.menu-toggle div', text: 'Data Tables'
    gov = css_select('li.menu-item').find { |li| li.at_css('a.menu-toggle div')&.text == 'Governance' }
    assert_equal ['Rules', 'Workflow Rules', 'Corpus Sources'], gov.css('ul.menu-sub a div').map(&:text)
    assert_includes gov['class'], 'open'
    data = css_select('li.menu-item').find { |li| li.at_css('a.menu-toggle div')&.text == 'Data Tables' }
    assert_empty data.css('ul.menu-sub a').select { |a| %w[Rules Corpus\ Sources].include?(a.text.strip) }
  end

  test 'an admin creates (auto and manual id), revises and retires a rule' do
    sign_in @admin
    get new_admin_rule_path
    assert_response :success
    post admin_rules_path, params: { rule: { corpus_scope: 'Hebrew OT', rule_id: '', rule_text: 'Be literal.', effective_date: Date.current, status: 'active' } }
    r = Rule.find_by!(rule_id: 'R-HEB-001')
    assert_redirected_to admin_rule_path(r)
    assert_equal @admin, r.updated_by
    post admin_rules_path, params: { rule: { corpus_scope: 'Hebrew OT', rule_id: 'R-HEB-014', rule_text: 'Manual.', effective_date: Date.current, status: 'active' } }
    assert Rule.exists?(rule_id: 'R-HEB-014')

    get edit_admin_rule_path(r)
    assert_response :success
    put admin_rule_path(r), params: { rule: { rule_text: 'Be more literal.', effective_date: Date.current, status: 'active', corpus_scope: 'Quran', rule_id: 'R-QUR-001' } }
    assert_equal [1, 2], Rule.where(rule_id: 'R-HEB-001').order(:version).pluck(:version)
    cur = Rule.active_for('R-HEB-001')
    assert_equal [2, 'Hebrew OT', 'Be more literal.'], [cur.version, cur.corpus_scope, cur.rule_text]
    refute r.reload.active?

    get admin_rules_path
    assert_response :success
    get admin_rule_path(cur)
    assert_response :success
    assert_match 'Version history', response.body
    put retire_admin_rule_path(cur)
    assert_nil Rule.active_for('R-HEB-001')
  end

  test 'mixing corpora is rejected and writes nothing' do
    sign_in @admin
    assert_no_difference -> { Rule.count } do
      post admin_rules_path, params: { rule: { corpus_scope: 'Quran', rule_id: 'R-HEB-020', rule_text: 'x', effective_date: Date.current, status: 'active' } }
    end
    assert_response :unprocessable_entity
    assert_no_difference -> { Rule.count } do
      post admin_rules_path, params: { rule: { corpus_scope: 'Hebrew OT', rule_text: '', effective_date: Date.current, status: 'active' } }
    end
    assert_response :unprocessable_entity
  end

  test 'a revision of an old version is refused' do
    sign_in @admin
    v1 = rule
    v1.publish_version!(rule_text: 'y', effective_date: Date.current, status: 'active')
    put admin_rule_path(v1), params: { rule: { rule_text: 'z', effective_date: Date.current, status: 'active' } }
    assert_equal 2, Rule.count
  end

  test 'there is no delete route' do
    sign_in @admin
    r = rule
    assert_no_difference -> { Rule.count } do
      assert_raises(ActionController::RoutingError) { delete admin_rule_path(r) }
    end
  end

  test 'a non-admin and a signed-out visitor cannot read or write' do
    r = rule
    sign_in @user
    post admin_rules_path, params: { rule: { corpus_scope: 'Quran', rule_text: 'x', effective_date: Date.current, status: 'active' } }
    put admin_rule_path(r), params: { rule: { rule_text: 'hacked', effective_date: Date.current, status: 'active' } }
    put retire_admin_rule_path(r)
    assert_equal [1, true, 'Be literal.'], [Rule.count, r.reload.active, r.rule_text]
    sign_out @user
    post admin_rules_path, params: { rule: { corpus_scope: 'Quran', rule_text: 'x', effective_date: Date.current, status: 'active' } }
    assert_equal 1, Rule.count
  end
end
