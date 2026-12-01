require Rails.root.join('lib/append_only_table')

class ProtectVersionedTables < ActiveRecord::Migration[7.0]
  # "Never delete old rows" and "the id never changes" hold at the database level for every versioned
  # table: DELETE and TRUNCATE are rejected and the identity / content columns can never be updated.
  def up
    AppendOnlyTable::VERSIONED.each { |table, columns| AppendOnlyTable.install_versioned!(table, columns) }
  end

  def down
    AppendOnlyTable::VERSIONED.each_key { |table| AppendOnlyTable.uninstall!(table) }
  end
end
