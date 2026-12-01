# An access token that lets a Grok Bot read LSV data through the MCP endpoint
# (POST /mcp, see McpController). Admins create connections in the admin panel,
# choose which data groups (scopes) each may read, and paste the token into the
# Grok Bot custom connector. Only a SHA-256 digest of the token is stored.
class GrokBotConnection < ApplicationRecord
  TOKEN_PREFIX = 'lsv_'.freeze
  BOT_NAMES = TranslationRun::BOT_NAMES
  WRITE_SCOPES = %w[decision_trail_write translation_runs_write verse_write].freeze

  SCOPES = {
    'scripture' => 'Scripture texts: sources, books, canons, verses and word-by-word morphology',
    'dictionary' => 'Dictionary entries and name mappings',
    'claims' => 'Claims, evidence, challenges and their reasonings (all users, including unpublished)',
    'translations' => 'Verse translations',
    'book_briefs' => 'Book Briefs: literary, historical and structural summaries of books (read-only)',
    'translation_runs' => 'Translation Runs: read runs, their status, rounds and token counts (read-only, no verse text)',
    'translation_runs_write' => 'WRITE: lets this Bot move a run through its statuses and report token usage (needs a Bot name below; cannot create or delete runs)',
    'verse_write' => 'WRITE (Manager only): lets the Manager write an APPROVED run\'s final verse to Text Contents.lsv_literal_reconstruction',
    'decision_trail' => 'Decision Trail: read the bots\' outputs for a Translation Run (read-only)',
    'decision_trail_write' => 'WRITE: lets this Bot append its OWN outputs to the Decision Trail (append-only; needs a Bot name below)',
    'governance' => 'Governance: rules, workflow rules, and which source editions each corpus may use (read-only)'
  }.freeze

  belongs_to :created_by, class_name: 'User', optional: true
  has_many :tool_calls, class_name: 'GrokBotToolCall', dependent: :delete_all

  # Set by #generate_token! and readable once, right after it, to show the admin.
  attr_reader :plain_token

  validates :name, presence: true, length: { maximum: 100 }
  validates :token_digest, presence: true, uniqueness: true
  validate :scopes_are_known
  validates :bot_name, inclusion: { in: BOT_NAMES }, allow_nil: true
  validate :writer_has_bot_name
  validate :verse_writer_is_manager

  before_validation :generate_token!, on: :create, if: -> { token_digest.blank? }
  before_validation { self.bot_name = bot_name.presence }
  before_validation { self.scopes = (scopes || []).reject(&:blank?).uniq }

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

  def scope?(name)
    scopes.include?(name.to_s)
  end

  def touch_usage!(ip)
    update_columns(last_used_at: Time.current, last_used_ip: ip) if last_used_at.nil? || last_used_at < 1.minute.ago
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[id name bot_name enabled token_prefix last_used_at created_at]
  end

  def self.ransackable_associations(_auth_object = nil)
    []
  end

  private

  def writer_has_bot_name
    errors.add(:bot_name, 'must be set for a connection that can write (Decision Trail, Translation Runs, final verse)') if WRITE_SCOPES.any? { |w| scope?(w) } && bot_name.blank?
  end

  def verse_writer_is_manager
    errors.add(:bot_name, 'must be Manager for a connection that can write the final verse') if scope?('verse_write') && bot_name.present? && bot_name != 'Manager'
  end

  def scopes_are_known
    unknown = scopes - SCOPES.keys
    errors.add(:scopes, "contains unknown values: #{unknown.join(', ')}") if unknown.any?
  end
end
