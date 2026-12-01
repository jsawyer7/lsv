ActiveAdmin.register CorpusSource do
  # The only write path for Corpus Sources. Bots read through MCP and cannot write.
  # Saving never edits a published row: "update" inserts the next version (see CorpusSource#publish_version!).
  # Rows are never deleted.
  permit_params :corpus, :source_id, :effective_date, :status

  menu label: "Corpus Sources", parent: "Governance", priority: 3

  actions :index, :show, :new, :create, :edit, :update

  config.sort_order = 'corpus_sources_id_asc'

  controller do
    layout "active_admin_custom"

    def scoped_collection
      CorpusSource.includes(:updated_by, source: :language)
    end

    # These overrides replace ActiveAdmin's create/update, so they authorize explicitly.
    def create
      authorize! ActiveAdmin::Auth::CREATE, CorpusSource
      attrs = permitted_params[:corpus_source].to_h.symbolize_keys.merge(updated_by: current_user)
      record = CorpusSource.publish_new!(attrs)
      redirect_to admin_corpus_source_path(record), notice: "Created #{record.corpus_sources_id}."
    rescue ActiveRecord::RecordInvalid => e
      @corpus_source = e.record
      render :new, status: :unprocessable_entity
    end

    def update
      @corpus_source = resource
      authorize! ActiveAdmin::Auth::UPDATE, @corpus_source
      unless @corpus_source.version == CorpusSource.where(corpus_sources_id: @corpus_source.corpus_sources_id).maximum(:version)
        return redirect_to resource_path, alert: "Only the latest version can be revised."
      end

      fresh = @corpus_source.publish_version!(permitted_params[:corpus_source].to_h.merge(updated_by: current_user))
      redirect_to admin_corpus_source_path(fresh), notice: "Saved as version #{fresh.version}."
    rescue ActiveRecord::RecordInvalid => e
      @corpus_source = e.record
      render :edit, status: :unprocessable_entity
    end
  end

  member_action :retire, method: :put do
    resource.retire!(by: current_user)
    redirect_to admin_corpus_source_path(resource), notice: "Retired. Bots will no longer see this binding."
  end

  action_item :retire, only: :show, if: -> { resource.active? && authorized?(:retire, resource) } do
    link_to "Retire", retire_admin_corpus_source_path(resource), method: :put,
                      data: { confirm: "Retire #{resource.corpus_sources_id}? Bots will no longer be allowed to use this source for #{resource.corpus}." }
  end

  filter :corpus_sources_id
  filter :corpus, as: :select, collection: CorpusSource::CORPORA
  filter :source
  filter :status, as: :select, collection: CorpusSource::STATUSES
  filter :active

  index do
    column("ID", :corpus_sources_id)
    column :corpus
    column(:source) { |c| c.source.display_name }
    column :version
    column(:status) { |c| status_tag c.status, class: c.active? ? "ok" : nil }
    column :effective_date
    column(:updated_by) { |c| c.updated_by&.email }
    actions defaults: false do |c|
      item "View", admin_corpus_source_path(c), class: "member_link"
    end
  end

  form do |f|
    f.semantic_errors
    f.inputs do
      if f.object.new_record?
        f.input :corpus, as: :select, collection: CorpusSource::CORPORA, include_blank: false
      else
        li { "<label class='label'>Corpus</label><p>#{ERB::Util.h(f.object.corpus)} · #{f.object.corpus_sources_id} (saving creates version #{f.object.version + 1})</p>".html_safe }
      end
      f.input :source, collection: Source.ordered.map { |s| [s.display_name, s.id] }, include_blank: false
      f.input :effective_date, as: :date_picker, input_html: { value: (f.object.effective_date || Date.current) }
      f.input :status, as: :select, collection: %w[active draft], include_blank: false,
                       hint: "Active makes this binding visible to bots. Draft is not visible to bots."
    end
    f.actions
  end

  show title: ->(c) { "#{c.corpus_sources_id} v#{c.version}" } do
    attributes_table do
      row :corpus_sources_id
      row :corpus
      row(:source) { |c| c.source.display_name }
      row :version
      row(:status) { |c| status_tag c.status, class: c.active? ? "ok" : nil }
      row :active
      row :effective_date
      row(:updated_by) { |c| c.updated_by&.email }
      row :created_at
    end

    panel "Version history" do
      table_for CorpusSource.where(corpus_sources_id: resource.corpus_sources_id).order(version: :desc) do
        column(:version) { |c| link_to "v#{c.version}", admin_corpus_source_path(c) }
        column(:source) { |c| c.source.code }
        column :status
        column :effective_date
        column(:updated_by) { |c| c.updated_by&.email }
        column :created_at
      end
    end
  end
end
