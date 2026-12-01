# A governance rule that defines how the LSV bots work together: routing,
# communication limits, Judge behavior, escalation and Manager behavior.
#
# Versioning: rule_id (e.g. "WR-001") never changes. Updating a rule inserts a new row
# with the next version and marks the previous one inactive (WorkflowRule#publish_version!).
# Rows are never deleted. The category and corpus_scope of a rule are fixed for its whole
# life; the text, applies_to, effective date and status can change between versions.
#
# Writes happen only through the admin dashboard (Admin::WorkflowRulesController).
# Bots read through MCP (LsvMcp::Tools::GetWorkflowRule, ListWorkflowRules) and never write.
class WorkflowRule < ApplicationRecord
  CATEGORIES = %w[routing communication_limit judge_behavior escalation manager_behavior].freeze
  CORPORA = ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran'].freeze
  ALL = 'all'.freeze
  CORPUS_SCOPES = (CORPORA + [ALL]).freeze
  STATUSES = %w[active retired draft].freeze
  ID_FORMAT = /\AWR-\d{3,}\z/
  IMMUTABLE = %w[rule_id rule_text category applies_to corpus_scope version effective_date].freeze

  belongs_to :updated_by, class_name: 'User', optional: true

  validates :rule_id, presence: true, format: { with: ID_FORMAT, message: 'must look like WR-001' }
  validates :version, numericality: { only_integer: true, greater_than_or_equal_to: 1 },
                      uniqueness: { scope: :rule_id }
  validates :category, inclusion: { in: CATEGORIES }
  validates :corpus_scope, inclusion: { in: CORPUS_SCOPES }
  validates :status, inclusion: { in: STATUSES }
  validates :applies_to, presence: true, length: { maximum: 100 }
  validates :rule_text, :effective_date, presence: true
  validate :active_matches_status
  validate :identity_matches_other_versions, on: :create
  validate :content_is_immutable, on: :update

  before_validation :assign_rule_id, on: :create
  before_validation :normalize
  before_validation { self.active = (status == 'active') }
  before_destroy { throw :abort }

  scope :active, -> { where(active: true) }

  def self.next_rule_id
    last = unscoped.where('rule_id ~ ?', '^WR-[0-9]+$')
                   .maximum(Arel.sql('CAST(SUBSTRING(rule_id FROM 4) AS INTEGER)')) || 0
    format('WR-%03d', last + 1)
  end

  # What bots read: WHERE active = true AND (applies_to = ? OR applies_to = 'all')
  def self.active_for_bot(bot)
    where(active: true).where('applies_to = ? OR applies_to = ?', bot, ALL)
  end

  # What bots read by id: WHERE rule_id = ? AND active = true
  def self.active_for(rule_id)
    where(rule_id: rule_id, active: true).first
  end

  # Saves a brand-new rule as version 1.
  def self.publish_new!(attributes)
    transaction do
      connection.execute("LOCK TABLE #{quoted_table_name} IN SHARE ROW EXCLUSIVE MODE")
      create!(attributes.merge(version: 1))
    end
  end

  # Inserts the next version of this rule; if it is active the previous active row is retired first.
  def publish_version!(attributes)
    self.class.transaction do
      latest = self.class.where(rule_id: rule_id).lock.order(:version).last
      attrs = attributes.symbolize_keys.slice(:rule_text, :applies_to, :effective_date, :status, :updated_by).merge(
        rule_id: rule_id, category: category, corpus_scope: corpus_scope, version: latest.version + 1
      )
      attrs[:applies_to] = latest.applies_to if attrs[:applies_to].blank?
      if attrs[:status].to_s == 'active'
        self.class.where(rule_id: rule_id, active: true)
            .find_each { |old| old.update!(status: 'retired', updated_by: attrs[:updated_by]) }
      end
      self.class.create!(attrs)
    end
  end

  def retire!(by: nil)
    update!(status: 'retired', updated_by: by || updated_by)
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[active applies_to category corpus_scope effective_date rule_id rule_text status updated_at version]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[updated_by]
  end

  private

  def assign_rule_id
    self.rule_id = self.class.next_rule_id if rule_id.blank?
  end

  # "all" is the one reserved word, matched exactly; bot names are kept as typed (trimmed).
  def normalize
    self.rule_id = rule_id.strip.upcase if rule_id.present?
    self.applies_to = applies_to.strip if applies_to.present?
    self.applies_to = ALL if applies_to.to_s.casecmp?(ALL)
  end

  def active_matches_status
    errors.add(:active, 'must be true only when status is active') if active != (status == 'active')
  end

  def identity_matches_other_versions
    other = self.class.where(rule_id: rule_id).where.not(id: id).first
    return unless other

    errors.add(:category, 'does not match the existing versions of this rule') if other.category != category
    errors.add(:corpus_scope, 'does not match the existing versions of this rule') if other.corpus_scope != corpus_scope
  end

  def content_is_immutable
    changed_content = changed & IMMUTABLE
    errors.add(:base, "Published content cannot be edited (#{changed_content.join(', ')}); insert a new version instead.") if changed_content.any?
  end
end
