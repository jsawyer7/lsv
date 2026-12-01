# One earlier approved verse. Written by write_final_verse right before the Manager overwrites
# Text Contents.lsv_literal_reconstruction: the old value, when it was replaced, and the run that replaced it.
# APPEND-ONLY (read-only once saved; a database trigger rejects UPDATE / DELETE / TRUNCATE).
class TextContentRevision < ApplicationRecord
  belongs_to :text_content
  belongs_to :translation_run

  validates :previous_value, presence: true

  before_destroy { throw :abort }

  def readonly?
    persisted? || super
  end
end
