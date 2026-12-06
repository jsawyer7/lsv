require 'test_helper'

# Keeps docs/spec_checklist.md and test/spec/*_spec_test.rb in lock-step: every spec line (checklist row) has a
# test named with its ID, and no test exists without a row. A row can never silently lose its test.
class SpecTraceabilityTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  CHECKLIST = Rails.root.join('docs/spec_checklist.md')
  STATUSES = ['✅', '⚠️', '🔀'].freeze
  PREFIXES = { 'BB' => 23, 'CS' => 20, 'RU' => 20, 'WR' => 23, 'DT' => 28, 'TR' => 29, 'BA' => 11 }.freeze # one per spec line, see the doc

  def rows
    @rows ||= File.readlines(CHECKLIST, chomp: true).filter_map do |line|
      m = line.match(/\A\| ([A-Z]{2}-\d+\.\d+) \| (.+?) \| (✅|⚠️|🔀) \| (.+) \|\z/)
      { id: m[1], spec: m[2], status: m[3], note: m[4] } if m
    end
  end

  def ids_with_tests
    @ids_with_tests ||= Dir[Rails.root.join('test/spec/*_spec_test.rb')].flat_map do |file|
      File.read(file).scan(/^\s*test '([A-Z]{2}-\d+\.\d+) /).flatten
    end
  end

  test 'every checklist row has exactly one valid status and a note' do
    assert_operator rows.size, :>, 100
    rows.each do |r|
      assert_includes STATUSES, r[:status], r[:id]
      assert_operator r[:note].strip.length, :>, 12, "#{r[:id]} needs an implementation note"
      assert_operator r[:spec].strip.length, :>=, 4, "#{r[:id]} needs the spec line"
    end
    assert_equal rows.map { |r| r[:id] }.uniq.size, rows.size, 'checklist IDs must be unique'
  end

  test 'every row that is not fully implemented explains why in its note' do
    rows.reject { |r| r[:status] == '✅' }.each do |r|
      assert_operator r[:note].length, :>, 25, "#{r[:id]} (#{r[:status]}) must explain the limitation or deviation"
    end
  end

  test 'every checklist row has a test, and every spec test has a row' do
    checklist_ids = rows.map { |r| r[:id] }
    assert_empty checklist_ids - ids_with_tests, 'checklist rows without a test'
    assert_empty ids_with_tests - checklist_ids, 'tests without a checklist row'
    assert_equal ids_with_tests.uniq.size, ids_with_tests.size, 'each ID is tested by exactly one test'
  end

  test 'the number of rows per spec matches the number of lines in the spec' do
    PREFIXES.each do |prefix, expected|
      assert_equal expected, rows.count { |r| r[:id].start_with?("#{prefix}-") }, "#{prefix} rows"
    end
    assert_equal PREFIXES.values.sum, rows.size
  end

  test 'the Corpus Sources and Rules rows keep the documented deviations visible' do
    deviation = rows.select { |r| r[:status] == '🔀' }.map { |r| r[:id] }
    assert_equal ['RU-3.3', 'TR-5.1'], deviation
    assert_match(/Greek OT\/LXX/, rows.find { |r| r[:id] == 'RU-3.3' }[:note])
    assert_match(/Jeff.*read-only/, rows.find { |r| r[:id] == 'TR-5.1' }[:note])
  end
end
