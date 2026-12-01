module LsvMcp
  module Tools
    class GetRule < LsvMcp::Tool
      requires_scope 'governance'
      tool_name 'get_rule'
      description 'Get one governance rule by its rule_id (e.g. R-HEB-014): the current active version only. ' \
                  'A rule applies only to its corpus_scope; never apply it to another corpus. Always returns the ' \
                  'live rule; do not reuse an earlier answer from memory. Read-only.'
      input_schema(
        properties: { rule_id: { type: 'string', maxLength: 30, description: 'Stable rule ID, e.g. "R-HEB-014".' } },
        required: %w[rule_id],
        additionalProperties: false
      )

      def run(rule_id:)
        rule = Rule.active_for(rule_id.strip.upcase) ||
               raise(Error, "No active rule #{rule_id.inspect}. It may be retired or not exist. Use list_rules to see active rules.")
        { rule: LsvMcp::Tools::GetRule.present(rule), count: 1 }
      end

      def self.present(rule)
        { rule_id: rule.rule_id, corpus_scope: rule.corpus_scope, version: rule.version,
          effective_date: rule.effective_date, rule_text: rule.rule_text }
      end
    end
  end
end
