class AddIdFormatChecks < ActiveRecord::Migration[7.0]
  # The BB-001 and CS-001 id formats were only validated by the models; rules, workflow rules,
  # translation runs and the decision trail already have the database check.
  def change
    add_check_constraint :book_briefs, "book_brief_id ~ '^BB-[0-9]{3,}$'", name: 'book_briefs_id_format_check'
    add_check_constraint :corpus_sources, "corpus_sources_id ~ '^CS-[0-9]{3,}$'", name: 'corpus_sources_id_format_check'
  end
end
