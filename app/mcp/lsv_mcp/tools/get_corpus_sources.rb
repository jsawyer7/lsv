module LsvMcp
  module Tools
    class GetCorpusSources < LsvMcp::Tool
      requires_scope 'governance'
      tool_name 'get_corpus_sources'
      description 'List the source editions a corpus is allowed to use (active bindings only). Use only these ' \
                  'sources for the corpus and never mix sources across corpora. Always returns the live bindings; ' \
                  'do not reuse an earlier answer from memory. Read-only.'
      input_schema(
        properties: {
          corpus: { type: 'string', enum: CorpusSource::CORPORA, description: 'The corpus to look up.' }
        },
        required: %w[corpus],
        additionalProperties: false
      )

      def run(corpus:)
        raise Error, "Unknown corpus #{corpus.inspect}. Use one of: #{CorpusSource::CORPORA.join(', ')}." unless CorpusSource::CORPORA.include?(corpus)

        rows = CorpusSource.active_for_corpus(corpus).includes(source: :language).order(:corpus_sources_id)
        sources = rows.map do |row|
          {
            corpus_sources_id: row.corpus_sources_id,
            source: row.source.code,
            source_name: row.source.name,
            language: row.source.language&.code,
            version: row.version,
            effective_date: row.effective_date
          }
        end
        { corpus: corpus, count: sources.size, sources: sources }
      end
    end
  end
end
