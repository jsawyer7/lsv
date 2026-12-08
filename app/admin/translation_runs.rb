ActiveAdmin.register TranslationRun do
  # Admin dashboard = the only place runs are created, and where admins override anything bots
  # can change. Bots read runs and update status / token counts through MCP only; they never
  # create or delete runs or touch parent_run_id. Runs are never deleted. No verse text is stored
  # or shown here: a run points at one Text Contents row.
  menu label: "Translation Runs", parent: "Operations", priority: 1

  actions :index, :show, :new, :create, :edit, :update

  config.sort_order = 'translation_run_id_asc'

  controller do
    layout "active_admin_custom"

    def scoped_collection
      TranslationRun.includes(:source, :parent_run, text_content: :book)
    end

    # Replaces ActiveAdmin's create/update, so it authorizes explicitly.
    def create
      authorize! ActiveAdmin::Auth::CREATE, TranslationRun
      p = params.require(:translation_run).permit(:run_type, :parent_run_id, :corpus, :source_id, :book_id, :unit_group, :unit,
                                                   :notes, assigned_bots: [])
      @translation_run = TranslationRun.new(run_type: p[:run_type].presence || 'original', notes: p[:notes],
                                            book_id: p[:book_id], unit_group: p[:unit_group], unit: p[:unit],
                                            assigned_bots: Array(p[:assigned_bots]).reject(&:blank?), created_by: current_user)
      if @translation_run.challenge?
        # A challenge is about the same verse, corpus and source as the run it disputes.
        parent = TranslationRun.find_by(id: p[:parent_run_id])
        @translation_run.parent_run = parent
        if parent
          @translation_run.assign_attributes(corpus: parent.corpus, source_id: parent.source_id, text_content_id: parent.text_content_id)
        end
      else
        @translation_run.assign_attributes(corpus: p[:corpus], source_id: p[:source_id])
        verse = TextContent.unscoped.find_by(source_id: p[:source_id], book_id: p[:book_id], unit_group: p[:unit_group], unit: p[:unit])
        @translation_run.text_content = verse
        @translation_run.errors.add(:base, "No verse found for that source, book, chapter and verse") unless verse
      end
      if @translation_run.errors.empty? && @translation_run.save
        redirect_to admin_translation_run_path(@translation_run), notice: "Created #{@translation_run.translation_run_id}."
      else
        @translation_run.valid? if @translation_run.errors.empty?
        render :new, status: :unprocessable_entity
      end
    end

    def update
      @translation_run = resource
      authorize! ActiveAdmin::Auth::UPDATE, @translation_run
      p = params.require(:translation_run).permit(:status, :current_round, :notes, :started_at, :completed_at, :token_counts_json, assigned_bots: [])
      attrs = p.to_h
      attrs[:assigned_bots] = Array(p[:assigned_bots]).reject(&:blank?) if p.key?(:assigned_bots)
      attrs[:started_at] = attrs[:started_at].presence
      attrs[:completed_at] = attrs[:completed_at].presence
      if @translation_run.update(attrs)
        redirect_to admin_translation_run_path(@translation_run), notice: "Updated #{@translation_run.translation_run_id}."
      else
        render :edit, status: :unprocessable_entity
      end
    end
  end

  before_build { |run| run.created_by = current_user if run.new_record? }

  filter :translation_run_id
  filter :run_type, as: :select, collection: TranslationRun::RUN_TYPES
  filter :corpus, as: :select, collection: TranslationRun::CORPORA
  filter :status, as: :select, collection: TranslationRun::STATUSES
  filter :source
  filter :current_round
  filter :created_at

  index do
    column("Run", :translation_run_id) { |r| link_to r.translation_run_id, admin_translation_run_path(r) }
    column :run_type
    column("Disputes") { |r| r.parent_run ? link_to(r.parent_run.translation_run_id, admin_translation_run_path(r.parent_run)) : "—" }
    column :corpus
    column("Verse") { |r| r.verse_reference }
    column :status
    column("Round") { |r| "#{r.current_round}/#{TranslationRun::MAX_ROUNDS}" }
    column("Decisions") { |r| r.decision_trails.count }
    column :started_at
    column :completed_at
    actions defaults: false do |r|
      item "View", admin_translation_run_path(r), class: "member_link"
      item "Edit", edit_admin_translation_run_path(r), class: "member_link"
    end
  end

  form do |f|
    f.semantic_errors
    if f.object.new_record?
      f.inputs "New run" do
        f.input :run_type, as: :select, collection: TranslationRun::RUN_TYPES, include_blank: false,
                           hint: "A challenge is a NEW run that disputes an earlier one."
        f.input :parent_run_id, as: :select, label: "Disputed run (challenges only)",
                                collection: TranslationRun.in_order.map { |r| ["#{r.translation_run_id} — #{r.verse_reference} (#{r.status})", r.id] },
                                include_blank: "— none (original run) —",
                                hint: "Required for a challenge. The corpus, verse and source are taken from this run."
      end
      f.inputs "Original run: what to translate (ignored for challenges)" do
        f.input :corpus, as: :select, collection: TranslationRun::CORPORA, include_blank: false
        f.input :source_id, as: :select, label: "Source", collection: Source.ordered.map { |s| [s.display_name, s.id] }, include_blank: false,
                            hint: "Must be an active Corpus Sources binding for the corpus."
        f.input :book_id, as: :select, label: "Book", collection: Book.ordered.map { |b| [b.display_name, b.id] }, include_blank: false
        f.input :unit_group, as: :number, label: "Chapter", input_html: { min: 0 }
        f.input :unit, as: :string, label: "Verse"
      end
    else
      f.inputs "Run #{f.object.translation_run_id} (admin override)" do
        li { "<label class='label'>Verse</label><p>#{ERB::Util.h(f.object.verse_reference)} · #{ERB::Util.h(f.object.corpus)} · #{ERB::Util.h(f.object.run_type)}#{f.object.parent_run ? " of #{ERB::Util.h(f.object.parent_run.translation_run_id)}" : ''}</p>".html_safe }
        f.input :status, as: :select, collection: TranslationRun::STATUSES, include_blank: false,
                         hint: "Admins can set any status. Over MCP only a connection with the translation_runs_write permission can set approved or rejected (once the Judge has ruled); the app and admins move runs through every other status."
        f.input :current_round, as: :select, collection: (1..TranslationRun::MAX_ROUNDS).to_a, include_blank: false,
                                hint: "Maximum #{TranslationRun::MAX_ROUNDS}; a third round escalates to Jeff."
        f.input :started_at, as: :string, input_html: { placeholder: "YYYY-MM-DD HH:MM" }
        f.input :completed_at, as: :string, input_html: { placeholder: "YYYY-MM-DD HH:MM" }
        f.input :token_counts_json, as: :text, label: "Token counts (JSON)", input_html: { rows: 6 },
                                    hint: 'Per bot, e.g. {"Judge": {"input_tokens": 100, "output_tokens": 50, "calls": 1}}'
      end
    end
    f.inputs "Assignment and notes" do
      f.input :assigned_bots, as: :check_boxes, collection: TranslationRun::BOT_NAMES
      f.input :notes, as: :text, input_html: { rows: 4 }, hint: "Do not put verse text here."
    end
    f.actions
  end

  show title: ->(r) { r.translation_run_id } do
    attributes_table do
      row :translation_run_id
      row :run_type
      row("Disputed run") { |r| r.parent_run ? link_to(r.parent_run.translation_run_id, admin_translation_run_path(r.parent_run)) : "—" }
      row :corpus
      row("Verse (reference only)") { |r| link_to r.verse_reference, admin_text_content_path(r.text_content) }
      row("Source") { |r| r.source.display_name }
      row(:status) { |r| status_tag r.status }
      row("Round") { |r| "#{r.current_round} of #{TranslationRun::MAX_ROUNDS}" }
      row(:assigned_bots) { |r| r.assigned_bots.join(", ").presence || "—" }
      row :started_at
      row :completed_at
      row(:created_by) { |r| r.created_by&.email }
      row :notes
      row :created_at
      row :updated_at
    end

    panel "Token counts by bot" do
      if resource.token_counts.blank?
        para "No usage reported yet."
      else
        table_for resource.token_counts.to_a do
          column("Bot") { |bot, _| bot }
          column("Input tokens") { |_, c| c["input_tokens"] }
          column("Output tokens") { |_, c| c["output_tokens"] }
          column("Calls") { |_, c| c["calls"] }
        end
      end
    end

    if resource.challenges.any?
      panel "Challenges raised against this run" do
        table_for resource.challenges.in_order do
          column("Run") { |c| link_to c.translation_run_id, admin_translation_run_path(c) }
          column :status
          column :started_at
        end
      end
    end

    panel "Decision Trail (by round, then bot)" do
      table_for resource.decision_trails.in_order do
        column(:decision_id) { |d| link_to d.decision_id, admin_decision_trail_path(d) }
        column :round_number
        column :bot_name
        column :output_type
        column :confidence
        column(:rule_ids_cited) { |d| d.rule_ids_cited.join(", ") }
        column(:output_text) { |d| truncate(d.output_text, length: 100) }
        column :created_at
      end
    end
  end
end
