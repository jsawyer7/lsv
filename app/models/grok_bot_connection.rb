# An access token that lets a Grok Bot read LSV data through the MCP endpoint
# (POST /mcp, see McpController). Admins create connections in the admin panel,
# choose which data groups (scopes) each may read, and paste the token into the
# Grok Bot custom connector. Only a SHA-256 digest of the token is stored.
#
# Permissions come from one of two places:
#   * a BotGroup (e.g. RL): the connection inherits the group's scopes and role, so every bot of a team has
#     the same access and a new team member needs no setup beyond picking the group;
#   * the connection itself (no group): its own scopes and bot_name (the role it speaks as).
# `name` is a free-text label ("RL - Rules Bot Team #2"); it carries no permission.
class GrokBotConnection < ApplicationRecord
  include BotAccess

  TOKEN_PREFIX = 'lsv_'.freeze
  BOT_NAMES = TranslationRun::BOT_NAMES
  WRITE_SCOPES = %w[decision_trail_write translation_runs_write verse_write].freeze
  # Scopes only the Manager may hold (a group or connection that has one must have the Manager role).
  MANAGER_ONLY_SCOPES = %w[translation_runs_write verse_write].freeze

  SCOPES = {
    'scripture' => 'Scripture texts: sources, books, canons, verses and word-by-word morphology',
    'dictionary' => 'Dictionary entries and name mappings',
    'claims' => 'Claims, evidence, challenges and their reasonings (all users, including unpublished)',
    'translations' => 'Verse translations',
    'book_briefs' => 'Book Briefs: literary, historical and structural summaries of books (read-only)',
    'translation_runs' => 'Translation Runs: read runs, their status, rounds and token counts (read-only, no verse text)',
    'translation_runs_write' => 'WRITE (Manager only): lets the Manager set ONE field of a run, its status to approved or rejected, once the Judge has ruled. Nothing else about a run can be changed by a bot',
    'verse_write' => 'WRITE (Manager only): lets the Manager write an APPROVED run\'s final verse to Text Contents.lsv_literal_reconstruction',
    'decision_trail' => 'Decision Trail: read every bot\'s outputs for every Translation Run (read-only)',
    'decision_trail_write' => 'WRITE: lets this Bot append its OWN outputs to the Decision Trail (append-only: no edit, no delete; needs a role)',
    'governance' => 'Governance: rules, workflow rules, and which source editions each corpus may use (read-only)'
  }.freeze

  # Checkbox list for the admin forms: every READ box first, then every WRITE box, each labelled as such, with the
  # Manager-only ones marked. (Each scope is its own box; "Translation Runs" is read-only, "... write" is separate.)
  def self.scope_options
    SCOPES.keys.sort_by { |k| [WRITE_SCOPES.include?(k) ? 1 : 0, SCOPES.keys.index(k)] }.map do |key|
      kind = WRITE_SCOPES.include?(key) ? 'WRITE' : 'READ'
      manager = MANAGER_ONLY_SCOPES.include?(key) ? ' [Manager role only]' : ''
      ["#{kind}: #{key.titleize}#{manager} — #{SCOPES[key].sub(/\AWRITE( \(Manager only\))?: /, '')}", key]
    end
  end

  belongs_to :created_by, class_name: 'User', optional: true
  belongs_to :bot_group, optional: true
  has_many :tool_calls, class_name: 'GrokBotToolCall', dependent: :delete_all

  # Set by #generate_token! and readable once, right after it, to show the admin.
  attr_reader :plain_token

  validates :name, presence: true, length: { maximum: 100 }
  validates :token_digest, presence: true, uniqueness: true
  validates :bot_name, inclusion: { in: BOT_NAMES }, allow_nil: true

  before_validation :generate_token!, on: :create, if: -> { token_digest.blank? }
  before_validation { self.bot_name = bot_name.presence }
  before_validation { self.scopes = (scopes || []).reject(&:blank?).uniq }
  # A connection in a group uses the group's permissions only. Its own are cleared, so leaving the group later
  # starts from no access instead of reviving stale settings.
  before_validation(if: :bot_group) do
    self.scopes = []
    self.bot_name = nil
  end

  scope :enabled, -> { where(enabled: true) }

  def self.digest(token)
    OpenSSL::Digest::SHA256.hexdigest(token.to_s)
  end

  # Finds the enabled connection for a presented token, or nil.
  def self.authenticate(token)
    return if token.blank? || !token.start_with?(TOKEN_PREFIX)

    enabled.find_by(token_digest: digest(token))
  end

  # Issues a new token, replacing any previous one (which stops working on save).
  def generate_token!
    @plain_token = "#{TOKEN_PREFIX}#{SecureRandom.base58(40)}"
    self.token_digest = self.class.digest(@plain_token)
    self.token_prefix = @plain_token.first(12)
    self.token_generated_at = Time.current
    @plain_token
  end

  def regenerate_token!
    generate_token!
    save!
    @plain_token
  end

  # What this connection may use: its group's scopes when it has a group, otherwise its own.
  def effective_scopes
    bot_group ? bot_group.scopes : scopes
  end

  # The role this connection speaks as (Translator, Judge, Manager ...): its group's, or its own bot_name.
  # What a bot writes is recorded under this, never under a name the bot supplies.
  def acting_as
    (bot_group ? bot_group.role : bot_name).presence
  end

  def scope?(name)
    effective_scopes.include?(name.to_s)
  end

  def touch_usage!(ip)
    update_columns(last_used_at: Time.current, last_used_ip: ip) if last_used_at.nil? || last_used_at < 1.minute.ago
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[id name bot_name bot_group_id enabled token_prefix last_used_at created_at]
  end

  def self.ransackable_associations(_auth_object = nil)
    []
  end

  private

  # BotAccess asks what applies to this connection (its group's, or its own).
  def access_scopes
    effective_scopes
  end

  def access_role
    acting_as
  end

  def role_field
    bot_group ? :bot_group : :bot_name
  end
end
