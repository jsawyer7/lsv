module LsvMcp
  module Tools
    class GetBookBrief < LsvMcp::Tool
      requires_scope 'book_briefs'
      tool_name 'get_book_brief'
      description 'Get the current (active) Book Brief: a literary, historical and structural summary of a book ' \
                  '(no theology) to read before writing a context note. Look it up by book_brief_id (e.g. BB-001), ' \
                  'or by book code (list_books) plus corpus. Always returns the live version; do not reuse an ' \
                  'earlier answer from memory. Read-only.'
      input_schema(
        properties: {
          book_brief_id: { type: 'string', maxLength: 20, description: 'Stable brief ID, e.g. "BB-001".' },
          book: { type: 'string', maxLength: 20, description: 'Book code, e.g. "GEN". Use with corpus.' },
          corpus: { type: 'string', enum: BookBrief::CORPORA, description: 'Required with book.' }
        },
        additionalProperties: false
      )

      def run(book_brief_id: nil, book: nil, corpus: nil)
        brief =
          if book_brief_id.present?
            BookBrief.active_for(book_brief_id.strip.upcase) ||
              raise(Error, "No active Book Brief #{book_brief_id.inspect}. It may be retired or not exist.")
          elsif book.present? && corpus.present?
            record = Book.unscoped.where('lower(code) = lower(?)', book.strip).first || raise(Error, "Unknown book #{book.inspect}. Call list_books.")
            BookBrief.where(book_id: record.id, corpus: corpus, active: true).first ||
              raise(Error, "No active Book Brief for #{record.code} (#{corpus}).")
          else
            raise Error, 'Provide book_brief_id, or both book and corpus.'
          end

        {
          book_brief: {
            book_brief_id: brief.book_brief_id,
            book: brief.book.code,
            book_name: brief.book.std_name,
            corpus: brief.corpus,
            version: brief.version,
            effective_date: brief.effective_date,
            brief_text: brief.brief_text
          },
          count: 1
        }
      end
    end
  end
end
