# A team's shared permissions. Code (RL, TR ...) names the group; its scopes and role are inherited by every
# GrokBotConnection that belongs to it, so a new bot in the team needs no permission setup beyond picking the
# group. Changing the group changes every member on its next request.
class BotGroup < ApplicationRecord
  include BotAccess

  CODE_FORMAT = /\A[A-Z][A-Z0-9]{1,9}\z/

  has_many :grok_bot_connections, dependent: :restrict_with_error

  validates :code, presence: true, format: { with: CODE_FORMAT, message: 'must be 2-10 capital letters or digits, starting with a letter (e.g. RL)' },
                   uniqueness: true
  validates :name, presence: true, length: { maximum: 100 }
  validates :role, inclusion: { in: GrokBotConnection::BOT_NAMES }, allow_nil: true

  before_validation { self.code = code.to_s.strip.upcase.presence }
  before_validation { self.role = role.presence }
  before_validation { self.scopes = (scopes || []).reject(&:blank?).uniq }

  scope :ordered, -> { order(:code) }

  def label
    "#{code} - #{name}"
  end

  def scope?(name)
    scopes.include?(name.to_s)
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[id code name role created_at]
  end

  def self.ransackable_associations(_auth_object = nil)
    []
  end

  private

  def access_scopes
    scopes
  end

  def access_role
    role
  end

  def role_field
    :role
  end
end
