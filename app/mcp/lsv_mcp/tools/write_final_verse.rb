module LsvMcp
  module Tools
    # The Manager writes the final approved verse of a run into the run's Text Contents row
    # (lsv_literal_reconstruction, and nothing else). Only after the Judge has approved the run.
    # Verse text is never stored in Operations and is kept out of the audit log (length and a
    # digest are logged instead).
    class WriteFinalVerse < LsvMcp::Tool
      requires_scope 'verse_write'
      writes_data!
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: false)
      tool_name 'write_final_verse'
      MAX_CHARS = 5000
      description 'MANAGER ONLY. After the Judge has approved a run (status approved), write its final verse to the run\'s ' \
                  'Text Contents row (lsv_literal_reconstruction). Only that one field changes; the source verse text is ' \
                  'never touched. Replaces any previous LSV reconstruction of that verse; the previous value is first saved ' \
                  'to the verse\'s revision history. Calling again with the same text changes nothing.'
      input_schema(
        properties: {
          translation_run_id: { type: 'string', maxLength: 20, description: 'The approved run, e.g. "TR-001".' },
          verse_text: { type: 'string', minLength: 1, maxLength: MAX_CHARS, description: 'The final approved LSV literal reconstruction.' }
        },
        required: %w[translation_run_id verse_text],
        additionalProperties: false
      )

      def self.loggable_arguments(args)
        args.to_h.transform_keys(&:to_s).tap do |a|
          text = a['verse_text'].to_s
          a['verse_text'] = "[#{text.length} chars sha256:#{OpenSSL::Digest::SHA256.hexdigest(text)[0, 12]}]" if a.key?('verse_text')
        end
      end

      def run(translation_run_id:, verse_text:)
        raise Error, 'Only the Manager can write the final verse.' unless connection.acting_as == 'Manager'

        text = verse_text.to_s.strip
        raise Error, 'verse_text cannot be blank.' if text.empty?
        raise Error, "verse_text is too long (#{text.length} characters; the limit is #{MAX_CHARS})." if text.length > MAX_CHARS

        translation_run = TranslationRun.find_by(translation_run_id: translation_run_id.to_s.strip.upcase) ||
                          raise(Error, "Unknown translation run #{translation_run_id.inspect}.")
        raise Error, "Run #{translation_run.translation_run_id} is #{translation_run.status}; the final verse can only be written once the Judge has approved it." unless translation_run.status == 'approved'

        verse = TextContent.unscoped.lock.find(translation_run.text_content_id)
        replaced = verse.lsv_literal_reconstruction.present? && verse.lsv_literal_reconstruction != text
        unchanged = verse.lsv_literal_reconstruction == text
        # Keep the old approved verse (same transaction: both happen or neither) before it is overwritten.
        revision = TextContentRevision.create!(text_content_id: verse.id, previous_value: verse.lsv_literal_reconstruction, translation_run: translation_run) if replaced
        # update_columns writes exactly this one column: no validations, no callbacks, nothing else.
        verse.update_columns(lsv_literal_reconstruction: text, updated_at: Time.current) unless unchanged
        { translation_run_id: translation_run.translation_run_id, text_content_id: verse.id, verse: translation_run.verse_reference,
          written: !unchanged, replaced_previous: replaced, previous_value_saved: replaced, revision_id: revision&.id, count: 1 }
      end
    end
  end
end
