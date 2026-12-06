# One piece of translation work on one verse (a Text Contents row). Created and moved through its
# statuses and rounds by the app (#advance!) or by admins on the dashboard. Over MCP bots only READ runs; the one
# exception is the Manager, who records the outcome (status approved or rejected) once the Judge has
# ruled (#record_outcome!, LsvMcp::Tools::UpdateTranslationRun). Bots never create or delete runs,
# never change parent_run_id, rounds, tokens or notes. NO verse text is stored here; the Manager writes
# the approved verse to Text Contents.lsv_literal_reconstruction (LsvMcp::Tools::WriteFinalVerse).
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

  # The moves the app makes (#advance!); admins can override to any status on the dashboard. Approved and
  # rejected are final for the app too: an admin must change them. No MCP tool reaches this table.
  TRANSITIONS = {
    'queued' => %w[in_progress escalated],
    'in_progress' => %w[rules_review escalated],
    'rules_review' => %w[judge_review in_progress escalated],
    'judge_review' => %w[approved rejected in_progress escalated]
  }.freeze
  # The outcomes the Manager may record over MCP (#record_outcome!). They are final.
  OUTCOMES = %w[approved rejected].freeze
  FINAL = OUTCOMES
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
  def verse_reference
    "#{text_content.book.code} #{text_content.unit_group}:#{text_content.unit} (#{source.code})"
  end

  # --- what the app does (never reachable over MCP) -----------------------------------

  # Moves the run to its next status. Increments the round when the work goes back to in_progress, and
  # escalates instead if that would pass the round limit. Stamps started_at / completed_at.
  # Returns { status:, current_round:, auto_escalated: }.
  def advance!(new_status)
    with_lock do
      raise TransitionError, "Unknown status #{new_status.inspect}. Use one of: #{STATUSES.join(', ')}." unless STATUSES.include?(new_status)

      allowed = TRANSITIONS.fetch(status, [])
      unless allowed.include?(new_status)
        raise TransitionError, "A run that is #{status} cannot go to #{new_status}." \
                               "#{allowed.empty? ? ' It is final; an admin must change it.' : " Allowed: #{allowed.join(', ')}."}"
      end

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

  # --- what the Manager may do (via MCP) ----------------------------------------------

  # Records the outcome of a run as the Manager: approved or rejected. Only allowed once the Judge has ruled,
  # i.e. the run is in judge_review and the Decision Trail holds the Judge's ruling for the run's current
  # round. Everything else about a run (its other statuses, rounds, tokens) is the app's or an admin's.
  # Asking for the outcome the run already has returns it unchanged, so a retry is harmless.
  # Returns { status:, already_recorded: }.
  def record_outcome!(outcome)
    with_lock do
      raise TransitionError, "Unknown outcome #{outcome.inspect}. Use one of: #{OUTCOMES.join(', ')}." unless OUTCOMES.include?(outcome)
      return { status: status, already_recorded: true } if status == outcome

      unless status == 'judge_review'
        raise TransitionError, "A run that is #{status} cannot be #{outcome}: an outcome can only be recorded while the run is " \
                               "judge_review.#{FINAL.include?(status) ? ' It is final for bots; an admin must change it.' : ''}"
      end
      unless DecisionTrail.uncached { decision_trails.where(bot_name: 'Judge', output_type: 'ruling', round_number: current_round).exists? }
        raise TransitionError, "The Judge has not recorded a ruling for round #{current_round} of #{translation_run_id} in the " \
                               'Decision Trail yet, so no outcome can be recorded.'
      end

      advance!(outcome)
      { status: status, already_recorded: false }
    end
  end

  # Adds a bot's token usage to the per-bot counts. For the app layer: no MCP tool calls this.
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
