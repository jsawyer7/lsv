# A governance rule that controls how translation work gets done. Each rule applies
# to exactly one corpus and rules are never mixed across corpora.
#
# Versioning: rule_id (e.g. "R-HEB-014") never changes. Updating a rule inserts a new
# row with the next version and marks the previous one inactive (Rule#publish_version!).
# Rows are never deleted; the rule text, corpus and id of a saved row never change.
#
# Writes happen only through the admin dashboard (Admin::RulesController).
# Bots read through MCP (LsvMcp::Tools::GetRule, ListRules) and never write.
class Rule < ApplicationRecord
  CORPORA = ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran'].freeze
  CORPUS_CODES = { 'Hebrew OT' => 'HEB', 'Greek OT/LXX' => 'LXX', 'Greek NT' => 'GNT', 'Quran' => 'QUR' }.freeze
  STATUSES = %w[active retired draft].freeze
  ID_FORMAT = /\AR-(HEB|LXX|GNT|QUR)-\d{3,}\z/
  IMMUTABLE = %w[rule_id rule_text corpus_scope version effective_date].freeze

  belongs_to :updated_by, class_name: 'User', optional: true

  validates :rule_id, presence: true, format: { with: ID_FORMAT, message: 'must look like R-HEB-014 (R-HEB, R-LXX, R-GNT or R-QUR)' }
  validates :version, numericality: { only_integer: true, greater_than_or_equal_to: 1 },
                      uniqueness: { scope: :rule_id }
  validates :corpus_scope, inclusion: { in: CORPORA }
  validates :status, inclusion: { in: STATUSES }
  validates :rule_text, :effective_date, presence: true
  validate :active_matches_status
  validate :id_matches_corpus
  validate :corpus_matches_other_versions, on: :create
  validate :content_is_immutable, on: :update

  before_validation :assign_rule_id, on: :create
  before_validation { self.rule_id = rule_id.strip.upcase if rule_id.present? }
  before_validation { self.active = (status == 'active') }
  before_destroy { throw :abort }

  scope :active, -> { where(active: true) }

  def self.next_rule_id(corpus_scope)
    code = CORPUS_CODES.fetch(corpus_scope)
    last = unscoped.where('rule_id ~ ?', "^R-#{code}-[0-9]+$")
                   .maximum(Arel.sql('CAST(SPLIT_PART(rule_id, \'-\', 3) AS INTEGER)')) || 0
    format('R-%s-%03d', code, last + 1)
  end

  # What bots read: SELECT * FROM rules WHERE rule_id = ? AND active = true
  def self.active_for(rule_id)
    where(rule_id: rule_id, active: true).first
  end

  # What bots list: every active rule of one corpus.
  def self.active_for_corpus(corpus_scope)
    where(active: true, corpus_scope: corpus_scope)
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
      attrs = attributes.symbolize_keys.slice(:rule_text, :effective_date, :status, :updated_by).merge(
        rule_id: rule_id, corpus_scope: corpus_scope, version: latest.version + 1
      )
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
    %w[active corpus_scope effective_date rule_id rule_text status updated_at version]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[updated_by]
  end

  private

  def assign_rule_id
    self.rule_id = self.class.next_rule_id(corpus_scope) if rule_id.blank? && CORPORA.include?(corpus_scope)
  end

  def active_matches_status
    errors.add(:active, 'must be true only when status is active') if active != (status == 'active')
  end

  def id_matches_corpus
    return unless rule_id.to_s.match?(ID_FORMAT) && CORPORA.include?(corpus_scope)

    errors.add(:rule_id, "must use #{CORPUS_CODES[corpus_scope]} for #{corpus_scope} (rules are never mixed across corpora)") unless rule_id.split('-')[1] == CORPUS_CODES[corpus_scope]
  end

  def corpus_matches_other_versions
    other = self.class.where(rule_id: rule_id).where.not(id: id).first
    errors.add(:corpus_scope, 'does not match the existing versions of this rule') if other && other.corpus_scope != corpus_scope
  end

  def content_is_immutable
    changed_content = changed & IMMUTABLE
    errors.add(:base, "Published content cannot be edited (#{changed_content.join(', ')}); insert a new version instead.") if changed_content.any?
  end
end
