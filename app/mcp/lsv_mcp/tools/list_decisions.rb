module LsvMcp
  module Tools
    class ListDecisions < LsvMcp::Tool
      requires_scope 'decision_trail'
      tool_name 'list_decisions'
      description 'List the Decision Trail of one Translation Run, ordered by round then bot (Lexicon, Book Owner, ' \
                  'Translator, Rules Checker, Judge). Other bots\' outputs in the same run are readable here, but only for runs ' \
                  'assigned to you (the Manager reads all runs). ' \
                  'Optionally filter by bot_name, round_number or output_type. Outputs are returned in full; use ' \
                  'limit/offset to page. Read-only.'
      input_schema(
        properties: {
          translation_run_id: { type: 'string', maxLength: 20, description: 'e.g. "TR-001".' },
          bot_name: { type: 'string', enum: DecisionTrail::BOTS },
          round_number: { type: 'integer', minimum: 1 },
          output_type: { type: 'string', enum: DecisionTrail::OUTPUT_TYPES },
          limit: { type: 'integer', minimum: 1, maximum: 100, description: 'Default 25.' },
          offset: { type: 'integer', minimum: 0 }
        },
        required: %w[translation_run_id],
        additionalProperties: false
      )

      def run(translation_run_id:, bot_name: nil, round_number: nil, output_type: nil, limit: nil, offset: nil)
        translation_run = TranslationRun.find_by(translation_run_id: translation_run_id.to_s.strip.upcase) ||
                          raise(Error, "Unknown translation run #{translation_run_id.inspect}.")
        GetDecision.ensure_readable!(translation_run, connection)
        scope = translation_run.decision_trails
        scope = scope.where(bot_name: bot_name) if bot_name
        scope = scope.where(round_number: round_number) if round_number
        scope = scope.where(output_type: output_type) if output_type
        total = scope.count
        limit = clamp_limit(limit, default: 25, max: 100)
        offset = [offset.to_i, 0].max
        rows = scope.in_order.limit(limit).offset(offset).map { |d| d.translation_run = translation_run; GetDecision.present(d) }
        { translation_run_id: translation_run.translation_run_id, run_status: translation_run.status, total: total,
          offset: offset, has_more: offset + rows.size < total, count: rows.size, decisions: rows }
      end
    end
  end
end
