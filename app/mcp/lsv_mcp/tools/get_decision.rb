module LsvMcp
  module Tools
    class GetDecision < LsvMcp::Tool
      requires_scope 'decision_trail'
      tool_name 'get_decision'
      description 'Get one Decision Trail entry by decision_id (e.g. DT-001), with the bot\'s full output exactly as ' \
                  'recorded. Entries are append-only and never change. Every bot can read every run\'s entries. Read-only.'
      input_schema(
        properties: { decision_id: { type: 'string', maxLength: 20, description: 'e.g. "DT-001".' } },
        required: %w[decision_id],
        additionalProperties: false
      )

      def run(decision_id:)
        entry = DecisionTrail.includes(:translation_run).find_by(decision_id: decision_id.to_s.strip.upcase) ||
                raise(Error, "Unknown decision #{decision_id.inspect}.")
        { decision: self.class.present(entry), count: 1 }
      end

      def self.present(entry)
        { decision_id: entry.decision_id, translation_run_id: entry.translation_run.translation_run_id, bot_name: entry.bot_name, recorded_by: entry.recorded_by,
          round_number: entry.round_number, output_type: entry.output_type, output_text: entry.output_text,
          rule_ids_cited: entry.rule_ids_cited, confidence: entry.confidence, client_request_id: entry.client_request_id, created_at: entry.created_at.utc.iso8601(3) }
      end
    end
  end
end
