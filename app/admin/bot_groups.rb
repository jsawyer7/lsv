ActiveAdmin.register BotGroup do
  permit_params :code, :name, :description, :role, scopes: []

  menu false
  actions :all
  config.filters = false
  config.sort_order = 'code_asc'

  controller do
    layout "active_admin_custom"
  end

  index do
    div class: "page-header mb-4" do
      div class: "d-flex flex-wrap justify-content-between align-items-start gap-3" do
        div do
          h1 "Bot Groups", class: "mb-2"
          para "A group is a team's shared permissions (e.g. RL for the rules bots). Every Grok Bot connection in a group inherits its role and data access.", class: "text-muted mb-0"
        end
        div do
          text_node link_to("Grok Bot Connections", admin_grok_bot_connections_path, class: "btn btn-outline-secondary me-2")
          text_node link_to("New Group", new_admin_bot_group_path, class: "btn btn-primary")
        end
      end
    end

    members = GrokBotConnection.group(:bot_group_id).count

    div class: "table-responsive" do
      table class: "table table-striped" do
        thead do
          tr do
            th "Code"
            th "Name"
            th "Role"
            th "Data access"
            th "Connections"
            th "Actions"
          end
        end
        tbody do
          bot_groups.each do |group|
            tr do
              td { span group.code, class: "badge bg-label-info" }
              td do
                div group.name, class: "fw-semibold"
                div truncate(group.description, length: 60), class: "text-muted small mt-1" if group.description.present?
              end
              td group.role || "—"
              td do
                if group.scopes.empty?
                  span "None", class: "text-muted"
                else
                  group.scopes.each { |s| span s.titleize, class: "badge bg-label-primary me-1" }
                end
              end
              td members.fetch(group.id, 0)
              td do
                div class: "d-flex gap-2" do
                  a "View", href: admin_bot_group_path(group), class: "btn btn-sm btn-outline-primary"
                  a "Edit", href: edit_admin_bot_group_path(group), class: "btn btn-sm btn-outline-info"
                  a "Delete", href: admin_bot_group_path(group), class: "btn btn-sm btn-outline-danger",
                              "data-method": "delete", "data-confirm": "Delete this group? It can only be deleted when no connection belongs to it."
                end
              end
            end
          end
        end
      end
    end
  end

  show title: ->(g) { g.label } do
    group = bot_group
    tools = LsvMcp::Server::TOOLS.select { |t| group.scope?(t.scope) }
    members = group.grok_bot_connections.order(:name).to_a

    div class: "d-flex flex-wrap justify-content-between align-items-center gap-3 mb-4" do
      div do
        h1 group.label, class: "mb-1 fw-bold text-dark"
        para "Role: #{group.role || 'none'}", class: "text-muted mb-0"
      end
      div class: "d-flex flex-wrap gap-2" do
        text_node link_to("Edit", edit_admin_bot_group_path(group), class: "btn btn-outline-primary px-3 py-2")
        text_node link_to("Back", admin_bot_groups_path, class: "btn btn-outline-secondary px-3 py-2")
      end
    end

    div class: "row g-4" do
      div class: "col-lg-6" do
        div class: "materio-card mb-4" do
          div class: "materio-header" do
            h5(class: "mb-0 fw-semibold") { i(class: "ri ri-database-2-line me-2"); text_node "Data this group can read / write" }
          end
          div class: "card-body p-4" do
            GrokBotConnection::SCOPES.each do |scope, label|
              allowed = group.scope?(scope)
              div class: "d-flex align-items-start mb-2" do
                i class: "ri #{allowed ? 'ri-checkbox-circle-fill text-success' : 'ri-close-circle-line text-muted'} me-2"
                div do
                  strong scope.titleize, class: allowed ? nil : "text-muted"
                  div label, class: "small text-muted"
                end
              end
            end
            div class: "mt-3 pt-3 border-top small" do
              strong "Tools exposed (#{tools.size}): "
              if tools.empty?
                span "none", class: "text-danger"
              else
                tools.each { |t| code t.tool_name, class: "me-1" }
              end
            end
            if group.description.present?
              div class: "mt-3 pt-3 border-top" do
                div simple_format(group.description)
              end
            end
          end
        end
      end

      div class: "col-lg-6" do
        div class: "materio-card" do
          div class: "materio-header" do
            h5(class: "mb-0 fw-semibold") { i(class: "ri ri-robot-2-line me-2"); text_node "Connections in this group (#{members.size})" }
          end
          div class: "card-body p-4" do
            if members.empty?
              para "No connection belongs to this group yet. Pick it when you create or edit a Grok Bot connection.", class: "text-muted mb-0"
            else
              members.each do |m|
                div class: "d-flex justify-content-between align-items-center mb-2" do
                  text_node link_to(m.name, admin_grok_bot_connection_path(m))
                  span(m.enabled ? "Enabled" : "Disabled", class: "badge bg-#{m.enabled ? 'success' : 'secondary'}")
                end
              end
            end
          end
        end
      end
    end
  end

  form do |f|
    div class: "page-header mb-4" do
      div class: "d-flex justify-content-between align-items-center" do
        div do
          h1(f.object.new_record? ? "New Bot Group" : "Edit Bot Group", class: "mb-2 text-primary")
          para "Changes apply to every connection in the group on its next request.", class: "text-muted mb-0"
        end
        div do
          text_node link_to("Back to Groups", admin_bot_groups_path, class: "btn btn-outline-secondary")
        end
      end
    end

    div class: "card" do
      div class: "card-header bg-primary text-white" do
        h5(class: "mb-0") { i(class: "ri ri-team-line me-2"); text_node "Group" }
      end
      div class: "card-body p-5" do
        f.semantic_errors(*f.object.errors.attribute_names)
        f.inputs do
          f.input :code, hint: "2-10 capital letters or digits, e.g. RL. Name the bots in the group after it (RL - Rules Bot Team #1).", input_html: { class: "form-control" }
          f.input :name, hint: "e.g. Rules Bots", input_html: { class: "form-control" }
          f.input :description, as: :text, input_html: { rows: 3, class: "form-control" }
          f.input :role, as: :select, collection: GrokBotConnection::BOT_NAMES, include_blank: "— none —",
                         hint: "Which LSV role every bot in this group speaks as. One group has one role (make one group per role, e.g. Judge). Required for any WRITE access. Manager is required for the two Manager-only boxes."
          f.input :scopes, as: :check_boxes, label: "Permissions (each box is its own permission: READ or WRITE)",
                           collection: GrokBotConnection.scope_options,
                           hint: "Tick only what this team needs. The WRITE boxes need a role above, and the [Manager role only] ones are disabled until the role is Manager."
        end

        script do
          raw <<~JS.html_safe
            (function () {
              var role = document.querySelector('#bot_group_role');
              if (!role) return;
              var managerOnly = #{GrokBotConnection::MANAGER_ONLY_SCOPES.to_json};
              function sync() {
                document.querySelectorAll('input[type=checkbox][name$="[scopes][]"]').forEach(function (box) {
                  if (managerOnly.indexOf(box.value) === -1) return;
                  box.disabled = role.value !== 'Manager';
                  if (box.disabled) box.checked = false;
                });
              }
              role.addEventListener('change', sync);
              sync();
            })();
          JS
        end

        div class: "mt-4 pt-4 border-top" do
          div class: "d-flex justify-content-end gap-3" do
            f.action :submit, label: (f.object.new_record? ? "Create group" : "Save"), button_html: { class: "materio-btn-primary" }
            f.action :cancel, label: "Cancel", wrapper_html: { class: "materio-btn-secondary" }
          end
        end
      end
    end
  end
end
