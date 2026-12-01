require Rails.root.join('lib/append_only_table')

class CreateTextContentRevisions < ActiveRecord::Migration[7.0]
  # History of Text Contents.lsv_literal_reconstruction. Text Contents keeps only the CURRENT approved verse;
  # each time the Manager replaces it (write_final_verse) the previous value is saved here with the run that
  # replaced it. Append-only (a trigger rejects UPDATE / DELETE / TRUNCATE). This is Text Contents history,
  # not an Operations table.
  def up
    create_table :text_content_revisions do |t|
      t.references :text_content, null: false, type: :uuid, foreign_key: { on_delete: :restrict }, index: true
      t.text :previous_value, null: false
      t.datetime :replaced_at, null: false, default: -> { 'now()' }
      t.references :translation_run, null: false, foreign_key: { on_delete: :restrict }, index: true
    end
    add_check_constraint :text_content_revisions, "btrim(previous_value) <> ''", name: 'text_content_revisions_previous_value_check'
    AppendOnlyTable.install!(:text_content_revisions)
  end

  def down
    AppendOnlyTable.uninstall!(:text_content_revisions)
    drop_table :text_content_revisions
  end
end
