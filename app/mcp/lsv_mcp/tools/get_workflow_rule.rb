module LsvMcp
  module Tools
    class GetWorkflowRule < LsvMcp::Tool
      requires_scope 'governance'
      tool_name 'get_workflow_rule'
      description 'Get one workflow rule by its rule_id (e.g. WR-001): the current active version only. Workflow ' \
                  'rules define how the LSV bots work together (routing, communication limits, Judge behavior, ' \
                  'escalation, Manager behavior). Always returns the live rule; do not reuse an earlier answer ' \
                  'from memory. Read-only.'
      input_schema(
        properties: { rule_id: { type: 'string', maxLength: 20, description: 'Stable rule ID, e.g. "WR-001".' } },
        required: %w[rule_id],
        additionalProperties: false
      )

      def run(rule_id:)
        rule = WorkflowRule.active_for(rule_id.strip.upcase) ||
               raise(Error, "No active workflow rule #{rule_id.inspect}. It may be retired or not exist. Use list_workflow_rules.")
        { workflow_rule: self.class.present(rule), count: 1 }
      end

      def self.present(rule)
        { rule_id: rule.rule_id, category: rule.category, applies_to: rule.applies_to, corpus_scope: rule.corpus_scope,
          version: rule.version, effective_date: rule.effective_date, rule_text: rule.rule_text }
      end
    end
  end
end
