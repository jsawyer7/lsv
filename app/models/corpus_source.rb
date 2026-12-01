# Binds a corpus to a source edition it may use, so bots cannot mix corpora.
#
# Versioning: corpus_sources_id (e.g. "CS-001") never changes. Updating a binding
# inserts a new row with the next version and marks the previous one inactive
# (CorpusSource#publish_version!). Rows are never deleted. The corpus of a binding
# is fixed for its whole life; the source edition, effective date and status can
# change from one version to the next.
#
# Writes happen only through the admin dashboard (Admin::CorpusSourcesController).
# Bots read through MCP (LsvMcp::Tools::GetCorpusSources) and never write.
class CorpusSource < ApplicationRecord
  CORPORA = ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran'].freeze
  STATUSES = %w[active retired draft].freeze
  ID_FORMAT = /\ACS-\d{3,}\z/
  IMMUTABLE = %w[corpus_sources_id corpus source_id version effective_date].freeze

  belongs_to :source
  belongs_to :updated_by, class_name: 'User', optional: true

  validates :corpus_sources_id, presence: true, format: { with: ID_FORMAT, message: 'must look like CS-001' }
  validates :version, numericality: { only_integer: true, greater_than_or_equal_to: 1 },
                      uniqueness: { scope: :corpus_sources_id }
  validates :corpus, inclusion: { in: CORPORA }
  validates :status, inclusion: { in: STATUSES }
  validates :effective_date, presence: true
  validate :active_matches_status
  validate :corpus_matches_other_versions, on: :create
  validate :edition_bound_once_per_corpus
  validate :content_is_immutable, on: :update

  before_validation :assign_id, on: :create
  before_validation { self.active = (status == 'active') }
  before_destroy { throw :abort }

  scope :active, -> { where(active: true) }

  def self.next_id
    last = unscoped.where('corpus_sources_id ~ ?', '^CS-[0-9]+$')
                   .maximum(Arel.sql('CAST(SUBSTRING(corpus_sources_id FROM 4) AS INTEGER)')) || 0
    format('CS-%03d', last + 1)
  end

  # What bots read: every active binding for a corpus.
  def self.active_for_corpus(corpus)
    where(active: true, corpus: corpus)
  end

  # Saves a brand-new binding as version 1.
  def self.publish_new!(attributes)
    transaction do
      connection.execute("LOCK TABLE #{quoted_table_name} IN SHARE ROW EXCLUSIVE MODE")
      create!(attributes.merge(version: 1))
    end
  end

  # Inserts the next version of this binding; if it is active the previous active row is retired first.
  def publish_version!(attributes)
    self.class.transaction do
      latest = self.class.where(corpus_sources_id: corpus_sources_id).lock.order(:version).last
      attrs = attributes.symbolize_keys.slice(:source_id, :effective_date, :status, :updated_by).merge(
        corpus_sources_id: corpus_sources_id, corpus: corpus, version: latest.version + 1
      )
      attrs[:source_id] = latest.source_id if attrs[:source_id].blank?
      if attrs[:status].to_s == 'active'
        self.class.where(corpus_sources_id: corpus_sources_id, active: true)
            .find_each { |old| old.update!(status: 'retired', updated_by: attrs[:updated_by]) }
      end
      self.class.create!(attrs)
    end
  end

  def retire!(by: nil)
    update!(status: 'retired', updated_by: by || updated_by)
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[active corpus corpus_sources_id effective_date source_id status updated_at version]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[source updated_by]
  end

  private

  def assign_id
    self.corpus_sources_id = self.class.next_id if corpus_sources_id.blank?
  end

  def active_matches_status
    errors.add(:active, 'must be true only when status is active') if active != (status == 'active')
  end

  def corpus_matches_other_versions
    other = self.class.where(corpus_sources_id: corpus_sources_id).where.not(id: id).first
    errors.add(:corpus, 'does not match the existing versions of this binding') if other && other.corpus != corpus
  end

  def edition_bound_once_per_corpus
    return unless active?

    clash = self.class.where(corpus: corpus, source_id: source_id, active: true).where.not(corpus_sources_id: corpus_sources_id).first
    errors.add(:base, "#{clash.corpus_sources_id} already binds this source to #{corpus}.") if clash
  end

  def content_is_immutable
    changed_content = changed & IMMUTABLE
    errors.add(:base, "Published content cannot be edited (#{changed_content.join(', ')}); insert a new version instead.") if changed_content.any?
  end
end
