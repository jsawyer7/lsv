ActiveAdmin.register BookBrief do
  # The only write path for Book Briefs. Bots read through MCP and cannot write.
  # Saving never edits published text: "update" inserts the next version (see BookBrief#publish_version!).
  # Rows are never deleted.
  permit_params :book_id, :corpus, :brief_text, :effective_date, :status

  menu parent: "Data Tables", label: "Book Briefs", priority: 5

  actions :index, :show, :new, :create, :edit, :update

  config.sort_order = 'book_brief_id_asc'

  controller do
    layout "active_admin_custom"

    def scoped_collection
      BookBrief.includes(:book, :updated_by)
    end

    # These overrides replace ActiveAdmin's create/update, so they authorize explicitly.
    def create
      authorize! ActiveAdmin::Auth::CREATE, BookBrief
      attrs = permitted_params[:book_brief].to_h.symbolize_keys.merge(updated_by: current_user)
      brief = BookBrief.publish_new!(attrs)
      redirect_to admin_book_brief_path(brief), notice: "Created #{brief.book_brief_id}."
    rescue ActiveRecord::RecordInvalid => e
      @book_brief = e.record
      render :new, status: :unprocessable_entity
    end

    def update
      @book_brief = resource
      authorize! ActiveAdmin::Auth::UPDATE, @book_brief
      unless @book_brief.version == BookBrief.where(book_brief_id: @book_brief.book_brief_id).maximum(:version)
        return redirect_to resource_path, alert: "Only the latest version can be revised."
      end

      fresh = @book_brief.publish_version!(permitted_params[:book_brief].to_h.merge(updated_by: current_user))
      redirect_to admin_book_brief_path(fresh), notice: "Saved as version #{fresh.version}."
    rescue ActiveRecord::RecordInvalid => e
      @book_brief = e.record
      render :edit, status: :unprocessable_entity
    end
  end

  member_action :retire, method: :put do
    resource.retire!(by: current_user)
    redirect_to admin_book_brief_path(resource), notice: "Retired. Bots will no longer see this brief."
  end

  action_item :retire, only: :show, if: -> { resource.active? && authorized?(:retire, resource) } do
    link_to "Retire", retire_admin_book_brief_path(resource), method: :put,
                      data: { confirm: "Retire #{resource.book_brief_id}? Bots will get no brief for this book until a new version is activated." }
  end

  filter :book_brief_id
  filter :book
  filter :corpus, as: :select, collection: BookBrief::CORPORA
  filter :status, as: :select, collection: BookBrief::STATUSES
  filter :active

  index do
    column("ID", :book_brief_id)
    column :book
    column :corpus
    column :version
    column(:status) { |b| status_tag b.status, class: b.active? ? "ok" : nil }
    column :effective_date
    column(:updated_by) { |b| b.updated_by&.email }
    actions defaults: false do |b|
      item "View", admin_book_brief_path(b), class: "member_link"
    end
  end

  form do |f|
    f.semantic_errors
    f.inputs do
      if f.object.new_record?
        f.input :book, collection: Book.ordered.map { |b| [b.display_name, b.id] }, include_blank: false
        f.input :corpus, as: :select, collection: BookBrief::CORPORA, include_blank: false
      else
        li { "<label class='label'>Book / corpus</label><p>#{ERB::Util.h(f.object.book.display_name)} · #{ERB::Util.h(f.object.corpus)} · #{f.object.book_brief_id} (saving creates version #{f.object.version + 1})</p>".html_safe }
      end
      f.input :brief_text, as: :text, input_html: { rows: 18 },
                           hint: "Literary, historical and structural context only. No theology."
      f.input :effective_date, as: :date_picker, input_html: { value: (f.object.effective_date || Date.current) }
      f.input :status, as: :select, collection: %w[active draft], include_blank: false,
                       hint: "Active replaces the current version for bots. Draft is not visible to bots."
    end
    f.actions
  end

  show title: ->(b) { "#{b.book_brief_id} v#{b.version}" } do
    attributes_table do
      row :book_brief_id
      row :book
      row :corpus
      row :version
      row(:status) { |b| status_tag b.status, class: b.active? ? "ok" : nil }
      row :active
      row :effective_date
      row(:updated_by) { |b| b.updated_by&.email }
      row :created_at
      row(:brief_text) { |b| simple_format(ERB::Util.h(b.brief_text)) }
    end

    panel "Version history" do
      table_for BookBrief.where(book_brief_id: resource.book_brief_id).order(version: :desc) do
        column(:version) { |b| link_to "v#{b.version}", admin_book_brief_path(b) }
        column :status
        column :effective_date
        column(:updated_by) { |b| b.updated_by&.email }
        column :created_at
      end
    end
  end
end
