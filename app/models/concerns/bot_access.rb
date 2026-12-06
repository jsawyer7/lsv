# Rules shared by anything that hands out MCP permissions: a GrokBotConnection that has its own scopes, and a
# BotGroup whose scopes its connections inherit. The including class says which scopes and role apply
# (access_scopes, access_role) and which attribute the role is stored in (role_field).
module BotAccess
  extend ActiveSupport::Concern

  included do
    validate :scopes_are_known
    validate :writer_has_a_role
    validate :manager_only_scopes_have_the_manager_role
  end

  private

  def scopes_are_known
    unknown = Array(scopes) - GrokBotConnection::SCOPES.keys
    errors.add(:scopes, "contains unknown values: #{unknown.join(', ')}") if unknown.any?
  end

  # What a bot writes is recorded under its role, so a writer must have one.
  def writer_has_a_role
    return unless (GrokBotConnection::WRITE_SCOPES & access_scopes).any? && access_role.blank?

    errors.add(role_field, 'must be set for access that can write (Decision Trail, run status, final verse)')
  end

  def manager_only_scopes_have_the_manager_role
    return if access_role.blank? || access_role == 'Manager'

    (GrokBotConnection::MANAGER_ONLY_SCOPES & access_scopes).each do |scope|
      errors.add(role_field, "must be Manager for access that has #{scope}")
    end
  end
end
