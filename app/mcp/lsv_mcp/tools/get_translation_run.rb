module LsvMcp
  module Tools
    class GetTranslationRun < LsvMcp::Tool
      requires_scope 'translation_runs'
      tool_name 'get_translation_run'
      description 'Get one Translation Run by translation_run_id (e.g. TR-001): its type, the disputed parent run (for a ' \
                  'challenge), corpus, the verse it works on (a reference and text_content_id; the verse text is in ' \
                  'get_verses / Text Contents), source, status, current_round (max 2 before escalation to Jeff), ' \
                  'assigned bots, per-bot token counts, timestamps, and any challenges raised against it. Read-only.'
      input_schema(
        properties: { translation_run_id: { type: 'string', maxLength: 20, description: 'e.g. "TR-001".' } },
        required: %w[translation_run_id],
        additionalProperties: false
      )

      def run(translation_run_id:)
        run = TranslationRun.includes(:source, :parent_run, :challenges, text_content: :book)
                            .find_by(translation_run_id: translation_run_id.to_s.strip.upcase) ||
              raise(Error, "Unknown translation run #{translation_run_id.inspect}.")
        { translation_run: self.class.present(run, detail: true), count: 1 }
      end

      # Never includes verse text.
      def self.present(run, detail: false)
        data = {
          translation_run_id: run.translation_run_id, run_type: run.run_type, parent_run_id: run.parent_run&.translation_run_id,
          corpus: run.corpus, text_content_id: run.text_content_id, verse: run.verse_reference, source: run.source.code,
          status: run.status, current_round: run.current_round, max_rounds: TranslationRun::MAX_ROUNDS,
          assigned_bots: run.assigned_bots, token_counts: run.token_counts,
          started_at: run.started_at&.utc&.iso8601, completed_at: run.completed_at&.utc&.iso8601, notes: run.notes
        }
        data[:challenges] = run.challenges.map(&:translation_run_id).sort if detail
        data
      end
    end
  end
end
