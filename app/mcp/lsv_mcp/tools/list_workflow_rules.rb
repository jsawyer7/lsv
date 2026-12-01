module LsvMcp
  module Tools
    class ListWorkflowRules < LsvMcp::Tool
      requires_scope 'governance'
      tool_name 'list_workflow_rules'
      description 'List the active workflow rules that apply to a bot: those addressed to that bot by name plus those ' \
                  'that apply to "all". Optionally narrow by category and by corpus (a corpus returns that corpus\'s ' \
                  'rules plus corpus-wide "all" rules; never apply a rule scoped to one corpus to another). Always ' \
                  'returns the live rules; do not reuse an earlier answer from memory. Read-only.'
      input_schema(
        properties: {
          applies_to: { type: 'string', minLength: 1, maxLength: 100, description: 'Bot name, e.g. "Judge". Rules for "all" are always included.' },
          category: { type: 'string', enum: WorkflowRule::CATEGORIES, description: 'Only this category.' },
          corpus: { type: 'string', enum: WorkflowRule::CORPORA, description: 'Only this corpus (plus rules scoped to all corpora).' }
        },
        required: %w[applies_to],
        additionalProperties: false
      )

      def run(applies_to:, category: nil, corpus: nil)
        bot = applies_to.to_s.strip
        raise Error, 'applies_to must be a bot name (or "all").' if bot.empty?
        raise Error, "Unknown category #{category.inspect}. Use one of: #{WorkflowRule::CATEGORIES.join(', ')}." if category && !WorkflowRule::CATEGORIES.include?(category)
        raise Error, "Unknown corpus #{corpus.inspect}. Use one of: #{WorkflowRule::CORPORA.join(', ')}." if corpus && !WorkflowRule::CORPORA.include?(corpus)

        scope = WorkflowRule.active_for_bot(bot)
        scope = scope.where(category: category) if category
        scope = scope.where(corpus_scope: [corpus, WorkflowRule::ALL]) if corpus
        rules = scope.order(:rule_id).map { |r| GetWorkflowRule.present(r) }
        { applies_to: bot, category: category, corpus: corpus, count: rules.size, workflow_rules: rules }
      end
    end
  end
end
