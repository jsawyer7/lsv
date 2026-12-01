# Database-level guarantees that Rails' schema.rb cannot represent (triggers), so they hold no matter
# who writes: the app, a console, an MCP tool or raw SQL.
#
#   * APPEND_ONLY tables (decision_trails, text_content_revisions): any UPDATE, DELETE or TRUNCATE raises.
#   * VERSIONED tables (book_briefs, corpus_sources, rules, workflow_rules, translation_runs): rows can
#     never be DELETEd or TRUNCATEd, and their identity / content columns can never be UPDATEd
#     (only flags such as active and status may change). translation_runs additionally keeps
#     parent_run_id fixed, so no one can re-parent a run.
#
# The migrations install the triggers; test_helper and the db:schema:load rake hook call install_all!
# again (idempotent) after a schema load. Production gets them from the migrations.
module AppendOnlyTable
  APPEND_ONLY = %w[decision_trails text_content_revisions].freeze

  # table => columns that can never change once the row exists
  VERSIONED = {
    'book_briefs' => %w[book_brief_id book_id corpus brief_text version effective_date],
    'corpus_sources' => %w[corpus_sources_id corpus source_id version effective_date],
    'rules' => %w[rule_id rule_text corpus_scope version effective_date],
    'workflow_rules' => %w[rule_id rule_text category applies_to corpus_scope version effective_date],
    'translation_runs' => %w[translation_run_id run_type parent_run_id corpus text_content_id source_id]
  }.freeze

  TABLES = APPEND_ONLY # kept for older callers

  module_function

  def install_all!(connection = ActiveRecord::Base.connection)
    APPEND_ONLY.each { |table| install!(table, connection) if connection.table_exists?(table) }
    VERSIONED.each { |table, columns| install_versioned!(table, columns, connection) if connection.table_exists?(table) }
  end

  def install!(table, connection = ActiveRecord::Base.connection)
    connection.execute(<<~SQL)
      CREATE OR REPLACE FUNCTION lsv_forbid_modification() RETURNS trigger AS $$
      BEGIN
        RAISE EXCEPTION '% is append-only: % is not allowed', TG_TABLE_NAME, TG_OP
          USING ERRCODE = 'integrity_constraint_violation';
      END;
      $$ LANGUAGE plpgsql;
    SQL
    connection.execute("DROP TRIGGER IF EXISTS #{table}_no_update_delete ON #{table}")
    connection.execute("DROP TRIGGER IF EXISTS #{table}_no_truncate ON #{table}")
    connection.execute("CREATE TRIGGER #{table}_no_update_delete BEFORE UPDATE OR DELETE ON #{table} " \
                       'FOR EACH ROW EXECUTE FUNCTION lsv_forbid_modification()')
    connection.execute("CREATE TRIGGER #{table}_no_truncate BEFORE TRUNCATE ON #{table} " \
                       'FOR EACH STATEMENT EXECUTE FUNCTION lsv_forbid_modification()')
  end

  def install_versioned!(table, immutable_columns, connection = ActiveRecord::Base.connection)
    connection.execute(<<~SQL)
      CREATE OR REPLACE FUNCTION lsv_forbid_deletion() RETURNS trigger AS $$
      BEGIN
        RAISE EXCEPTION '% rows are never deleted: % is not allowed', TG_TABLE_NAME, TG_OP
          USING ERRCODE = 'integrity_constraint_violation';
      END;
      $$ LANGUAGE plpgsql;
    SQL
    connection.execute(<<~SQL)
      CREATE OR REPLACE FUNCTION lsv_forbid_column_change() RETURNS trigger AS $$
      DECLARE col text;
      BEGIN
        FOREACH col IN ARRAY TG_ARGV LOOP
          IF (to_jsonb(OLD) -> col) IS DISTINCT FROM (to_jsonb(NEW) -> col) THEN
            RAISE EXCEPTION '%.% can never change once the row exists', TG_TABLE_NAME, col
              USING ERRCODE = 'integrity_constraint_violation';
          END IF;
        END LOOP;
        RETURN NEW;
      END;
      $$ LANGUAGE plpgsql;
    SQL
    %w[no_delete no_truncate no_content_change].each { |suffix| connection.execute("DROP TRIGGER IF EXISTS #{table}_#{suffix} ON #{table}") }
    connection.execute("CREATE TRIGGER #{table}_no_delete BEFORE DELETE ON #{table} FOR EACH ROW EXECUTE FUNCTION lsv_forbid_deletion()")
    connection.execute("CREATE TRIGGER #{table}_no_truncate BEFORE TRUNCATE ON #{table} FOR EACH STATEMENT EXECUTE FUNCTION lsv_forbid_deletion()")
    args = immutable_columns.map { |c| connection.quote(c) }.join(', ')
    connection.execute("CREATE TRIGGER #{table}_no_content_change BEFORE UPDATE ON #{table} " \
                       "FOR EACH ROW EXECUTE FUNCTION lsv_forbid_column_change(#{args})")
  end

  def installed?(table, connection = ActiveRecord::Base.connection)
    names = connection.select_values("SELECT tgname FROM pg_trigger WHERE tgrelid = '#{table}'::regclass AND NOT tgisinternal")
    if APPEND_ONLY.include?(table.to_s)
      names.include?("#{table}_no_update_delete") && names.include?("#{table}_no_truncate")
    else
      %w[no_delete no_truncate no_content_change].all? { |suffix| names.include?("#{table}_#{suffix}") }
    end
  end

  def uninstall!(table, connection = ActiveRecord::Base.connection)
    %w[no_update_delete no_truncate no_delete no_content_change].each { |suffix| connection.execute("DROP TRIGGER IF EXISTS #{table}_#{suffix} ON #{table}") }
  end
end
