ActiveAdmin.register Rule do
  # The only write path for Rules. Bots read through MCP and cannot write.
  # Saving never edits a published row: "update" inserts the next version (see Rule#publish_version!).
  # Rows are never deleted.
  permit_params :rule_id, :rule_text, :corpus_scope, :effective_date, :status

  menu label: "Rules", parent: "Governance", priority: 1

  actions :index, :show, :new, :create, :edit, :update

  config.sort_order = 'rule_id_asc'

  controller do
    layout "active_admin_custom"

    def scoped_collection
      Rule.includes(:updated_by)
    end

    # These overrides replace ActiveAdmin's create/update, so they authorize explicitly.
    def create
      authorize! ActiveAdmin::Auth::CREATE, Rule
      attrs = permitted_params[:rule].to_h.symbolize_keys.merge(updated_by: current_user)
      record = Rule.publish_new!(attrs)
      redirect_to admin_rule_path(record), notice: "Created #{record.rule_id}."
    rescue ActiveRecord::RecordInvalid => e
      @rule = e.record
      render :new, status: :unprocessable_entity
    end

    def update
      @rule = resource
      authorize! ActiveAdmin::Auth::UPDATE, @rule
      unless @rule.version == Rule.where(rule_id: @rule.rule_id).maximum(:version)
        return redirect_to resource_path, alert: "Only the latest version can be revised."
      end

      fresh = @rule.publish_version!(permitted_params[:rule].to_h.merge(updated_by: current_user))
      redirect_to admin_rule_path(fresh), notice: "Saved as version #{fresh.version}."
    rescue ActiveRecord::RecordInvalid => e
      @rule = e.record
      render :edit, status: :unprocessable_entity
    end
  end

  member_action :retire, method: :put do
    resource.retire!(by: current_user)
    redirect_to admin_rule_path(resource), notice: "Retired. Bots will no longer see this rule."
  end

  action_item :retire, only: :show, if: -> { resource.active? && authorized?(:retire, resource) } do
    link_to "Retire", retire_admin_rule_path(resource), method: :put,
                      data: { confirm: "Retire #{resource.rule_id}? Bots will no longer see this rule." }
  end

  filter :rule_id
  filter :corpus_scope, as: :select, collection: Rule::CORPORA
  filter :status, as: :select, collection: Rule::STATUSES
  filter :active
  filter :rule_text

  index do
    column("Rule ID", :rule_id)
    column :corpus_scope
    column(:rule_text) { |r| truncate(r.rule_text, length: 120) }
    column :version
    column(:status) { |r| status_tag r.status, class: r.active? ? "ok" : nil }
    column :effective_date
    column(:updated_by) { |r| r.updated_by&.email }
    actions defaults: false do |r|
      item "View", admin_rule_path(r), class: "member_link"
    end
  end

  form do |f|
    f.semantic_errors
    f.inputs do
      if f.object.new_record?
        f.input :corpus_scope, as: :select, collection: Rule::CORPORA, include_blank: false,
                               hint: "A rule applies to one corpus only and is never mixed across corpora."
        f.input :rule_id, as: :string, required: false,
                          hint: "Optional, e.g. R-HEB-014 (R-HEB, R-LXX, R-GNT, R-QUR). Leave blank to assign the next number."
      else
        li { "<label class='label'>Rule / corpus</label><p>#{ERB::Util.h(f.object.rule_id)} · #{ERB::Util.h(f.object.corpus_scope)} (saving creates version #{f.object.version + 1})</p>".html_safe }
      end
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
      table_for Rule.where(rule_id: resource.rule_id).order(version: :desc) do
        column(:version) { |r| link_to "v#{r.version}", admin_rule_path(r) }
        column :status
        column :effective_date
        column(:updated_by) { |r| r.updated_by&.email }
        column :created_at
      end
    end
  end
end
