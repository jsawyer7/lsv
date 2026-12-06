# One bot's output in one round of a Translation Run. APPEND-ONLY: rows are never
# updated or deleted (the model is read-only once saved and a database trigger rejects
# UPDATE / DELETE / TRUNCATE). decision_id (DT-001) is immutable. No verse text is
# stored here; verses stay in text_contents.
#
# Bots write their own rows through the MCP tool record_decision (LsvMcp::Tools::RecordDecision);
# bot_name (the role) and recorded_by (the connection's name, e.g. "RL - Rules Bot Team #2") are taken from the
# bot's connection, never from the bot's input.
class DecisionTrail < ApplicationRecord
  BOTS = ['Lexicon', 'Book Owner', 'Translator', 'Rules Checker', 'Judge'].freeze
  OUTPUT_TYPES = %w[word_file context_note draft review ruling escalation].freeze
  CONFIDENCES = %w[high medium low].freeze
  ID_FORMAT = /\ADT-\d{3,}\z/
  RULE_ID_FORMAT = /\A(R-(HEB|LXX|GNT|QUR)-\d{3,}|WR-\d{3,})\z/
  MAX_OUTPUT_CHARS = 200_000

  belongs_to :translation_run

  # decision_id is assigned at insert time (before_create), so a write that fails validation never uses up a DT number.
  validates :decision_id, format: { with: ID_FORMAT }, uniqueness: true, allow_nil: true
  validates :bot_name, inclusion: { in: BOTS }
  validates :output_type, inclusion: { in: OUTPUT_TYPES }
  validates :confidence, inclusion: { in: CONFIDENCES }, allow_nil: true
  validates :round_number, numericality: { only_integer: true, greater_than_or_equal_to: 1 }
  validates :output_text, presence: true, length: { maximum: MAX_OUTPUT_CHARS }
  validates :client_request_id, length: { maximum: 100 }, allow_nil: true
  validates :recorded_by, length: { maximum: 100 }, allow_nil: true
  validates :client_request_id, uniqueness: { scope: %i[translation_run_id bot_name round_number] }, allow_nil: true
  validate :round_is_within_the_run
  validate :rule_ids_are_real

  before_create :assign_decision_id
  before_validation :normalize
  before_destroy { throw :abort }

  # Ordered by round, then bot (in workflow order), then insertion. Built when used, never at class-load
  # time: the app must boot (db:create, asset precompile) with no database yet. BOTS are constants, not input.
  def self.bot_order_sql
    Arel.sql("round_number, array_position(ARRAY[#{BOTS.map { |b| connection.quote(b) }.join(',')}]::varchar[], bot_name), id")
  end
  scope :in_order, -> { order(bot_order_sql) }

  # Append-only: nothing that has been saved can be changed or destroyed through ActiveRecord.
  def readonly?
    persisted? || super
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[decision_id translation_run_id bot_name round_number output_type confidence created_at output_text client_request_id recorded_by]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[translation_run]
  end

  # The same write again? (client retry) Compares what the bot said, not when.
  def same_output_as?(other)
    normalize
    other.normalize
    %i[output_type output_text rule_ids_cited confidence].all? { |a| self[a] == other[a] }
  end

  def normalize
    self.rule_ids_cited = Array(rule_ids_cited).map { |r| r.to_s.strip.upcase }.reject(&:empty?).uniq
    self.confidence = nil if confidence.blank?
    self.client_request_id = client_request_id.to_s.strip.presence
  end

  private

  def assign_decision_id
    return if decision_id.present?

    self.id ||= self.class.connection.select_value("SELECT nextval('#{self.class.sequence_name}')").to_i
    self.decision_id = format('DT-%03d', id)
  end

  # Rounds follow the run: 1..MAX_ROUNDS, and never ahead of the run's current round.
  def round_is_within_the_run
    return unless translation_run && round_number.is_a?(Integer)

    if round_number > TranslationRun::MAX_ROUNDS
      errors.add(:round_number, "cannot be more than #{TranslationRun::MAX_ROUNDS} (a run escalates to Jeff after round #{TranslationRun::MAX_ROUNDS})")
    elsif round_number > translation_run.current_round
      errors.add(:round_number, "is ahead of the run's current round (#{translation_run.current_round})")
    end
  end

  # Every cited rule must exist (any version), so a bot cannot cite a rule that is not in LSV.
  def rule_ids_are_real
    ids = Array(rule_ids_cited)
    bad = ids.grep_v(RULE_ID_FORMAT)
    errors.add(:rule_ids_cited, "has malformed rule IDs: #{bad.join(', ')} (expected R-HEB-014 or WR-001 style)") if bad.any?
    return if bad.any?

    known = Rule.where(rule_id: ids).distinct.pluck(:rule_id) + WorkflowRule.where(rule_id: ids).distinct.pluck(:rule_id)
    missing = ids - known
    errors.add(:rule_ids_cited, "cites rules that do not exist: #{missing.join(', ')}") if missing.any?
  end
end
