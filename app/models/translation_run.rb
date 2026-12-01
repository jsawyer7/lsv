# One piece of translation work on one verse (a Text Contents row). Created and edited by
# admins on the dashboard (admin overrides); bots read it and update only its status and
# token counts through MCP (LsvMcp::Tools::UpdateTranslationRun). Bots never create or delete
# runs and never change parent_run_id. NO verse text is stored here; the Manager writes the
# approved verse to Text Contents.lsv_literal_reconstruction (LsvMcp::Tools::WriteFinalVerse).
#
# The same row is updated on status changes. A challenge to a run is a NEW row whose
# parent_run_id points at the disputed run. translation_run_id (TR-001) never changes.
class TranslationRun < ApplicationRecord
  RUN_TYPES = %w[original challenge].freeze
  CORPORA = ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran'].freeze
  STATUSES = %w[queued in_progress rules_review judge_review escalated approved rejected].freeze
  MAX_ROUNDS = 2
  BOT_NAMES = ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge', 'Manager'].freeze
  ID_FORMAT = /\ATR-\d{3,}\z/
  IMMUTABLE = %w[translation_run_id run_type parent_run_id corpus text_content_id source_id].freeze

  # Moves a bot may make (admins can override to any status on the dashboard). Approved,
  # rejected and escalated runs are final for bots.
  BOT_TRANSITIONS = {
    'queued' => %w[in_progress escalated],
    'in_progress' => %w[rules_review escalated],
    'rules_review' => %w[judge_review in_progress escalated],
    'judge_review' => %w[approved rejected in_progress escalated]
  }.freeze
  JUDGE_ONLY = %w[approved rejected].freeze
  FINAL = %w[approved rejected].freeze
  # Statuses in which the bots' work (Decision Trail entries) is recorded.
  WORKING = %w[in_progress rules_review judge_review].freeze

  class TransitionError < StandardError; end

  # Form-only fields the admin dashboard uses to look up the verse (never stored on the run).
  attr_accessor :book_id, :unit_group, :unit

  belongs_to :text_content
  belongs_to :source
  belongs_to :parent_run, class_name: 'TranslationRun', optional: true
  belongs_to :created_by, class_name: 'User', optional: true
  has_many :challenges, class_name: 'TranslationRun', foreign_key: :parent_run_id, inverse_of: :parent_run, dependent: :restrict_with_error
  has_many :decision_trails, dependent: :restrict_with_error

  validates :translation_run_id, presence: true, format: { with: ID_FORMAT, message: 'must look like TR-001' }, uniqueness: true
  validates :run_type, inclusion: { in: RUN_TYPES }
  validates :corpus, inclusion: { in: CORPORA }
  validates :status, inclusion: { in: STATUSES }
  validates :current_round, numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: MAX_ROUNDS }
  validate :parent_matches_run_type
  validate :source_matches_text_content
  validate :source_is_bound_to_corpus, on: :create
  validate :assigned_bots_are_known
  validate :token_counts_are_valid
  validate :token_counts_json_is_valid
  validate :content_is_immutable, on: :update

  before_validation :assign_translation_run_id, on: :create
  before_destroy { throw :abort }

  scope :in_order, -> { order(:translation_run_id) }

  def challenge?
    run_type == 'challenge'
  end

  def working?
    WORKING.include?(status)
  end

  # Decision Trail entries are recorded while the bots are working; an escalation entry may
  # also be recorded once the run has been escalated (the Manager packages it for Jeff).
  def accepts_decision?(output_type)
    working? || (status == 'escalated' && output_type == 'escalation')
  end

  # A reference to the verse WITHOUT its text, e.g. "GEN 1:1 (MT_WLC)".
  # Who may read this run's Decision Trail: a bot only if the run is assigned to it. The Manager (routes and
  # reports) reads every run, and so does a connection with no bot identity (Jeff / admin tokens).
  def trail_readable_by?(bot_name)
    bot_name.blank? || bot_name == 'Manager' || Array(assigned_bots).include?(bot_name)
  end

  def verse_reference
    "#{text_content.book.code} #{text_content.unit_group}:#{text_content.unit} (#{source.code})"
  end

  # --- what bots may do (via MCP) -----------------------------------------------------

  # Moves the run to a new status as a bot. Increments the round when the work goes back to
  # in_progress, and escalates instead if that would pass the round limit. Returns
  # { status:, current_round:, auto_escalated: }.
  def advance_by_bot!(new_status, bot_name:)
    with_lock do
      raise TransitionError, "Unknown status #{new_status.inspect}. Use one of: #{STATUSES.join(', ')}." unless STATUSES.include?(new_status)

      allowed = BOT_TRANSITIONS.fetch(status, [])
      unless allowed.include?(new_status)
        raise TransitionError, "A run that is #{status} cannot go to #{new_status}." \
                               "#{allowed.empty? ? ' It is final for bots; an admin must change it.' : " Allowed: #{allowed.join(', ')}."}"
      end
      raise TransitionError, 'Only the Judge can approve or reject a run.' if JUDGE_ONLY.include?(new_status) && bot_name != 'Judge'

      attrs = {}
      auto_escalated = false
      if new_status == 'in_progress' && %w[rules_review judge_review].include?(status)
        if current_round >= MAX_ROUNDS
          new_status = 'escalated'
          auto_escalated = true
        else
          attrs[:current_round] = current_round + 1
        end
      end
      attrs[:status] = new_status
      attrs[:started_at] = Time.current if new_status == 'in_progress' && started_at.nil?
      attrs[:completed_at] = Time.current if FINAL.include?(new_status)
      update!(attrs)
      { status: status, current_round: current_round, auto_escalated: auto_escalated }
    end
  end

  # Adds a bot's token usage to the per-bot counts.
  def add_tokens!(bot, input_tokens:, output_tokens:)
    raise TransitionError, "Unknown bot #{bot.inspect}." unless BOT_NAMES.include?(bot)

    with_lock do
      counts = token_counts.deep_dup
      entry = counts[bot] || { 'input_tokens' => 0, 'output_tokens' => 0, 'calls' => 0 }
      entry['input_tokens'] += input_tokens.to_i
      entry['output_tokens'] += output_tokens.to_i
      entry['calls'] += 1
      counts[bot] = entry
      update!(token_counts: counts)
      counts
    end
  end

  # --- admin dashboard helpers --------------------------------------------------------

  def token_counts_json
    JSON.pretty_generate(token_counts || {})
  end

  def token_counts_json=(text)
    @token_counts_json_error = false
    self.token_counts = text.to_s.strip.empty? ? {} : JSON.parse(text)
  rescue JSON::ParserError
    @token_counts_json_error = true
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[translation_run_id run_type parent_run_id corpus text_content_id source_id status current_round
       started_at completed_at notes created_at updated_at]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[decision_trails created_by parent_run source challenges]
  end

  private

  def assign_translation_run_id
    return if translation_run_id.present?

    self.id ||= self.class.connection.select_value("SELECT nextval('#{self.class.sequence_name}')").to_i
    self.translation_run_id = format('TR-%03d', id)
  end

  def parent_matches_run_type
    if challenge?
      return errors.add(:parent_run_id, 'is required for a challenge (the disputed run)') if parent_run_id.blank?
      return errors.add(:parent_run_id, 'must point to an existing run') unless parent_run
      return errors.add(:parent_run_id, 'cannot be the run itself') if persisted? && parent_run_id == id

      errors.add(:corpus, "must match the disputed run (#{parent_run.corpus}); corpora are never mixed") if parent_run.corpus != corpus
      errors.add(:text_content_id, 'must be the same verse as the disputed run') if parent_run.text_content_id != text_content_id
    elsif parent_run_id.present?
      errors.add(:parent_run_id, 'must be empty for an original run')
    end
  end

  def source_matches_text_content
    return unless text_content && source

    errors.add(:source_id, "must be the source of the verse (#{text_content.source&.code})") if text_content.source_id != source_id
  end

  # The corpus may only use source editions bound to it in Corpus Sources.
  def source_is_bound_to_corpus
    return unless source && CORPORA.include?(corpus)
    return if challenge? && parent_run&.source_id == source_id && parent_run.corpus == corpus
    return if CorpusSource.active_for_corpus(corpus).where(source_id: source_id).exists?

    errors.add(:source_id, "#{source.code} is not an active Corpus Sources binding for #{corpus}")
  end

  def assigned_bots_are_known
    unknown = Array(assigned_bots) - BOT_NAMES
    errors.add(:assigned_bots, "contains unknown bots: #{unknown.join(', ')}") if unknown.any?
  end

  # { "Judge" => { "input_tokens" => 0, "output_tokens" => 0, "calls" => 0 }, ... }
  def token_counts_are_valid
    return errors.add(:token_counts, 'must be an object keyed by bot name') unless token_counts.is_a?(Hash)

    token_counts.each do |bot, entry|
      unless BOT_NAMES.include?(bot) && entry.is_a?(Hash) &&
             entry.all? { |k, v| %w[input_tokens output_tokens calls].include?(k) && v.is_a?(Integer) && v >= 0 }
        errors.add(:token_counts, "is invalid for #{bot.inspect} (expected a known bot with integer input_tokens, output_tokens, calls)")
      end
    end
  end

  def token_counts_json_is_valid
    errors.add(:token_counts_json, 'is not valid JSON') if @token_counts_json_error
  end

  def content_is_immutable
    changed_content = changed & IMMUTABLE
    errors.add(:base, "#{changed_content.join(', ')} cannot be changed after a run is created") if changed_content.any?
  end
end
