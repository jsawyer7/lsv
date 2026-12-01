module LsvMcp
  module Tools
    class ListRules < LsvMcp::Tool
      requires_scope 'governance'
      tool_name 'list_rules'
      description 'List the active governance rules of one corpus. Rules never cross corpora: only the rules ' \
                  'of the corpus you are working in apply. Always returns the live rules; do not reuse an ' \
                  'earlier answer from memory. Read-only.'
      input_schema(
        properties: { corpus: { type: 'string', enum: Rule::CORPORA, description: 'The corpus whose rules to list.' } },
        required: %w[corpus],
        additionalProperties: false
      )

      def run(corpus:)
        raise Error, "Unknown corpus #{corpus.inspect}. Use one of: #{Rule::CORPORA.join(', ')}." unless Rule::CORPORA.include?(corpus)

        rules = Rule.active_for_corpus(corpus).order(:rule_id).map { |r| GetRule.present(r) }
        { corpus: corpus, count: rules.size, rules: rules }
      end
    end
  end
end
