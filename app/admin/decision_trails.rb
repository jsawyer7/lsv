ActiveAdmin.register DecisionTrail do
  # READ-ONLY here: the Decision Trail is append-only. Bots add rows through MCP
  # (record_decision); nobody creates, edits or deletes a row from the dashboard.
  menu label: "Decision Trail", parent: "Operations", priority: 2

  actions :index, :show

  config.sort_order = 'id_desc'

  controller do
    layout "active_admin_custom"

    def scoped_collection
      DecisionTrail.includes(:translation_run)
    end
  end

  filter :decision_id
  filter :translation_run, collection: -> { TranslationRun.in_order.map { |r| [r.translation_run_id, r.id] } }
  filter :bot_name, as: :select, collection: DecisionTrail::BOTS
  filter :output_type, as: :select, collection: DecisionTrail::OUTPUT_TYPES
  filter :round_number
  filter :confidence, as: :select, collection: DecisionTrail::CONFIDENCES
  filter :output_text
  filter :created_at

  index do
    column("ID", :decision_id) { |d| link_to d.decision_id, admin_decision_trail_path(d) }
    column("Run") { |d| link_to d.translation_run.translation_run_id, admin_translation_run_path(d.translation_run) }
    column :round_number
    column :bot_name
    column :output_type
    column :confidence
    column(:rule_ids_cited) { |d| d.rule_ids_cited.join(", ") }
    column(:output_text) { |d| truncate(d.output_text, length: 100) }
    column :created_at
  end

  show title: ->(d) { d.decision_id } do
    attributes_table do
      row :decision_id
      row(:translation_run) { |d| link_to d.translation_run.translation_run_id, admin_translation_run_path(d.translation_run) }
      row :round_number
      row :bot_name
      row(:recorded_by) { |d| d.recorded_by.presence || "—" }
      row :output_type
      row :confidence
      row(:rule_ids_cited) { |d| d.rule_ids_cited.join(", ").presence || "—" }
      row :created_at
      row(:output_text) { |d| simple_format(ERB::Util.h(d.output_text)) }
    end
  end
end
