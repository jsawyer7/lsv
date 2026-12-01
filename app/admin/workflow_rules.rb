ActiveAdmin.register WorkflowRule do
  # The only write path for Workflow Rules. Bots read through MCP and cannot write.
  # Saving never edits a published row: "update" inserts the next version (see WorkflowRule#publish_version!).
  # Rows are never deleted.
  permit_params :rule_id, :rule_text, :category, :applies_to, :corpus_scope, :effective_date, :status

  menu label: "Workflow Rules", parent: "Governance", priority: 2

  actions :index, :show, :new, :create, :edit, :update

  config.sort_order = 'rule_id_asc'

  controller do
    layout "active_admin_custom"

    def scoped_collection
      WorkflowRule.includes(:updated_by)
    end

    # These overrides replace ActiveAdmin's create/update, so they authorize explicitly.
    def create
      authorize! ActiveAdmin::Auth::CREATE, WorkflowRule
      attrs = permitted_params[:workflow_rule].to_h.symbolize_keys.merge(updated_by: current_user)
      record = WorkflowRule.publish_new!(attrs)
      redirect_to admin_workflow_rule_path(record), notice: "Created #{record.rule_id}."
    rescue ActiveRecord::RecordInvalid => e
      @workflow_rule = e.record
      render :new, status: :unprocessable_entity
    end

    def update
      @workflow_rule = resource
      authorize! ActiveAdmin::Auth::UPDATE, @workflow_rule
      unless @workflow_rule.version == WorkflowRule.where(rule_id: @workflow_rule.rule_id).maximum(:version)
        return redirect_to resource_path, alert: "Only the latest version can be revised."
      end

      fresh = @workflow_rule.publish_version!(permitted_params[:workflow_rule].to_h.merge(updated_by: current_user))
      redirect_to admin_workflow_rule_path(fresh), notice: "Saved as version #{fresh.version}."
    rescue ActiveRecord::RecordInvalid => e
      @workflow_rule = e.record
      render :edit, status: :unprocessable_entity
    end
  end

  member_action :retire, method: :put do
    resource.retire!(by: current_user)
    redirect_to admin_workflow_rule_path(resource), notice: "Retired. Bots will no longer see this rule."
  end

  action_item :retire, only: :show, if: -> { resource.active? && authorized?(:retire, resource) } do
    link_to "Retire", retire_admin_workflow_rule_path(resource), method: :put,
                      data: { confirm: "Retire #{resource.rule_id}? Bots will no longer see this rule." }
  end

  filter :rule_id
  filter :category, as: :select, collection: WorkflowRule::CATEGORIES
  filter :applies_to
  filter :corpus_scope, as: :select, collection: WorkflowRule::CORPUS_SCOPES
  filter :status, as: :select, collection: WorkflowRule::STATUSES
  filter :active
  filter :rule_text

  index do
    column("Rule ID", :rule_id)
    column :category
    column :applies_to
    column :corpus_scope
    column(:rule_text) { |r| truncate(r.rule_text, length: 100) }
    column :version
    column(:status) { |r| status_tag r.status, class: r.active? ? "ok" : nil }
    column :effective_date
    actions defaults: false do |r|
      item "View", admin_workflow_rule_path(r), class: "member_link"
    end
  end

  form do |f|
    f.semantic_errors
    f.inputs do
      if f.object.new_record?
        f.input :category, as: :select, collection: WorkflowRule::CATEGORIES, include_blank: false,
                           hint: "manager_behavior: how the Manager bot assigns run IDs, routes verses between bots, tracks status, logs token counts and packages escalations."
        f.input :corpus_scope, as: :select, collection: WorkflowRule::CORPUS_SCOPES, include_blank: false,
                               hint: "One corpus, or all. Corpora are never mixed."
        f.input :rule_id, as: :string, required: false, hint: "Optional, e.g. WR-001. Leave blank to assign the next number."
      else
        li { "<label class='label'>Rule</label><p>#{ERB::Util.h(f.object.rule_id)} · #{ERB::Util.h(f.object.category)} · #{ERB::Util.h(f.object.corpus_scope)} (saving creates version #{f.object.version + 1})</p>".html_safe }
      end
      f.input :applies_to, as: :string, hint: 'A bot name (e.g. Judge, Manager), or "all".'
      f.input :rule_text, as: :text, input_html: { rows: 10 }
      f.input :effective_date, as: :date_picker, input_html: { value: (f.object.effective_date || Date.current) }
      f.input :status, as: :select, collection: %w[active draft], include_blank: false,
                       hint: "Active replaces the current version for bots. Draft is not visible to bots."
    end
    f.actions
  end

  show title: ->(r) { "#{r.rule_id} v#{r.version}" } do
    attributes_table do
      row :rule_id
      row :category
      row :applies_to
      row :corpus_scope
      row :version
      row(:status) { |r| status_tag r.status, class: r.active? ? "ok" : nil }
      row :active
      row :effective_date
      row(:updated_by) { |r| r.updated_by&.email }
      row :created_at
      row(:rule_text) { |r| simple_format(ERB::Util.h(r.rule_text)) }
    end

    panel "Version history" do
      table_for WorkflowRule.where(rule_id: resource.rule_id).order(version: :desc) do
        column(:version) { |r| link_to "v#{r.version}", admin_workflow_rule_path(r) }
        column :applies_to
        column :status
        column :effective_date
        column(:updated_by) { |r| r.updated_by&.email }
        column :created_at
      end
    end
  end
end
