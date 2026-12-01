module LsvMcp
  module Tools
    class ListTranslationRuns < LsvMcp::Tool
      requires_scope 'translation_runs'
      tool_name 'list_translation_runs'
      description 'List Translation Runs in id order (TR-001 first), optionally filtered by status, corpus, run_type, or the ' \
                  'disputed parent run. Verse text is never included. Read-only.'
      input_schema(
        properties: {
          status: { type: 'string', enum: TranslationRun::STATUSES },
          corpus: { type: 'string', enum: TranslationRun::CORPORA },
          run_type: { type: 'string', enum: TranslationRun::RUN_TYPES },
          parent_run_id: { type: 'string', maxLength: 20, description: 'List the challenges raised against this run, e.g. "TR-001".' },
          limit: { type: 'integer', minimum: 1, maximum: 100, description: 'Default 25.' },
          offset: { type: 'integer', minimum: 0 }
        },
        additionalProperties: false
      )

      def run(status: nil, corpus: nil, run_type: nil, parent_run_id: nil, limit: nil, offset: nil)
        scope = TranslationRun.includes(:source, :parent_run, text_content: :book)
        scope = scope.where(status: status) if status
        scope = scope.where(corpus: corpus) if corpus
        scope = scope.where(run_type: run_type) if run_type
        if parent_run_id
          parent = TranslationRun.find_by(translation_run_id: parent_run_id.to_s.strip.upcase) || raise(Error, "Unknown translation run #{parent_run_id.inspect}.")
          scope = scope.where(parent_run_id: parent.id)
        end
        total = scope.count
        limit = clamp_limit(limit, default: 25, max: 100)
        offset = [offset.to_i, 0].max
        runs = scope.order(:id).limit(limit).offset(offset).map { |r| GetTranslationRun.present(r) }
        { total: total, offset: offset, has_more: offset + runs.size < total, count: runs.size, translation_runs: runs }
      end
    end
  end
end
