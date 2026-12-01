ENV['RAILS_ENV'] ||= 'test'
require_relative '../config/environment'
require 'rails/test_help'
require 'minitest/mock'
require Rails.root.join('lib/append_only_table')
require Rails.root.join('test/support/run_factory')
require Rails.root.join('test/support/spec_helpers')

# schema.rb cannot hold triggers, so (re)install the append-only ones after any schema load.
AppendOnlyTable.install_all!

class ActiveSupport::TestCase
  # Run tests in parallel with specified workers
  parallelize(workers: :number_of_processors)
  parallelize_setup { |_worker| AppendOnlyTable.install_all! }

  # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
  fixtures :all

  include RunFactory
  include SpecHelpers

  # Asserts the DATABASE rejects the block's statement (a constraint, FK or trigger), inside a savepoint so
  # later statements still run, and that the failure is the real violation, not "transaction aborted".
  def assert_db_rejects(message = nil, &block)
    error = assert_raises(ActiveRecord::StatementInvalid, message) { ActiveRecord::Base.transaction(requires_new: true, &block) }
    refute_kind_of PG::InFailedSqlTransaction, error.cause, "#{message}: failed only because an earlier statement aborted the transaction"
    error
  end

  # Add more helper methods to be used by all tests here...
end
