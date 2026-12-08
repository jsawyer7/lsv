# Rules shared by anything that hands out MCP permissions: a GrokBotConnection that has its own scopes, and a
# BotGroup whose scopes its connections inherit. The including class says which scopes and role apply
# (access_scopes, access_role) and which attribute the role is stored in (role_field).
module BotAccess
  extend ActiveSupport::Concern

  included do
    validate :scopes_are_known
    validate :writer_has_a_role
  end

  private

  def scopes_are_known
    unknown = Array(scopes) - GrokBotConnection::SCOPES.keys
    errors.add(:scopes, "contains unknown values: #{unknown.join(', ')}") if unknown.any?
  end

  # What a bot appends to the Decision Trail is recorded under its role, so that writer must have one. The run
  # outcome and final verse writes (translation_runs_write, verse_write) need no role: an admin decides which
  # groups get them, and every call is audited.
  def writer_has_a_role
    return unless access_scopes.include?('decision_trail_write') && access_role.blank?

    errors.add(role_field, 'must be set for access that can write to the Decision Trail')
  end
end
