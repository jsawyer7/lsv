# A versioned, theology-free summary of a book (literary, historical and structural
# context only) that the Book Owner reads before writing a context note.
#
# Versioning: book_brief_id (e.g. "BB-001") never changes. Changing brief_text
# inserts a new row with the next version and marks the previous one inactive
# (BookBrief.publish!). Rows are never updated in their content and never deleted.
#
# Writes happen only through the admin dashboard (Admin::BookBriefsController).
# Bots read through MCP (LsvMcp::Tools::GetBookBrief) and never write.
class BookBrief < ApplicationRecord
  CORPORA = ['Hebrew OT', 'Greek OT/LXX', 'Greek NT', 'Quran'].freeze
  STATUSES = %w[active retired draft].freeze
  ID_FORMAT = /\ABB-\d{3,}\z/
  IMMUTABLE = %w[book_brief_id book_id corpus brief_text version effective_date].freeze

  belongs_to :book
  belongs_to :updated_by, class_name: 'User', optional: true

  validates :book_brief_id, presence: true, format: { with: ID_FORMAT, message: 'must look like BB-001' }
  validates :version, numericality: { only_integer: true, greater_than_or_equal_to: 1 },
                      uniqueness: { scope: :book_brief_id }
  validates :corpus, inclusion: { in: CORPORA }
  validates :status, inclusion: { in: STATUSES }
  validates :brief_text, :effective_date, presence: true
  validate :active_matches_status
  validate :identity_matches_other_versions, on: :create
  validate :one_active_brief_per_book_and_corpus
  validate :content_is_immutable, on: :update

  before_validation :assign_brief_id, on: :create
  before_validation :sync_active_with_status
  before_destroy { throw :abort }

  scope :active, -> { where(active: true) }
  scope :history, -> { order(:book_brief_id, version: :desc) }

  def self.next_brief_id
    last = unscoped.where('book_brief_id ~ ?', '^BB-[0-9]+$').maximum(Arel.sql("CAST(SUBSTRING(book_brief_id FROM 4) AS INTEGER)")) || 0
    format('BB-%03d', last + 1)
  end

  # The one place bots (and everything else) read the current text.
  def self.active_for(book_brief_id)
    where(book_brief_id: book_brief_id, active: true).first
  end

  # Saves a brand-new brief as version 1.
  def self.publish_new!(attributes)
    transaction do
      lock_table_for_ids
      create!(attributes.merge(version: 1))
    end
  end

  # Inserts the next version of this brief and retires this one if the new row is active.
  # Raises ActiveRecord::RecordInvalid if the new row is invalid (nothing is changed).
  def publish_version!(attributes)
    self.class.transaction do
      latest = self.class.where(book_brief_id: book_brief_id).lock.order(:version).last
      attrs = attributes.symbolize_keys.slice(:brief_text, :effective_date, :status, :updated_by).merge(
        book_brief_id: book_brief_id, book_id: book_id, corpus: corpus, version: latest.version + 1
      )
      # The old active row is retired first (same transaction) so the one-active-row index holds.
      if attrs[:status].to_s == 'active'
        self.class.where(book_brief_id: book_brief_id, active: true)
            .find_each { |old| old.update!(status: 'retired', updated_by: attrs[:updated_by]) }
      end
      self.class.create!(attrs)
    end
  end

  def retire!(by: nil)
    update!(status: 'retired', updated_by: by || updated_by)
  end

  def self.lock_table_for_ids
    connection.execute("LOCK TABLE #{quoted_table_name} IN SHARE ROW EXCLUSIVE MODE")
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[active book_brief_id book_id corpus effective_date status updated_at version brief_text]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[book updated_by]
  end

  private

  def assign_brief_id
    return if book_brief_id.present?

    self.book_brief_id = self.class.next_brief_id
  end

  def sync_active_with_status
    self.active = (status == 'active')
  end

  def active_matches_status
    errors.add(:active, 'must be true only when status is active') if active != (status == 'active')
  end

  # A brief belongs to one book and corpus for its whole life.
  def identity_matches_other_versions
    other = self.class.where(book_brief_id: book_brief_id).where.not(id: id).first
    return unless other

    errors.add(:book_id, 'does not match the existing versions of this brief') if other.book_id != book_id
    errors.add(:corpus, 'does not match the existing versions of this brief') if other.corpus != corpus
  end

  def one_active_brief_per_book_and_corpus
    return unless active?

    clash = self.class.where(book_id: book_id, corpus: corpus, active: true).where.not(book_brief_id: book_brief_id).first
    errors.add(:base, "#{clash.book_brief_id} is already the active brief for this book and corpus.") if clash
  end

  def content_is_immutable
    changed_content = changed & IMMUTABLE
    errors.add(:base, "Published content cannot be edited (#{changed_content.join(', ')}); insert a new version instead.") if changed_content.any?
  end
end
