module LsvMcp
  module Tools
    # Appends one row to the Decision Trail as the role this connection has (its bot group's, or its own).
    # The role is never an input, so a bot cannot write as another bot; recorded_by is the connection's name
    # (which bot of a team wrote it). There is no tool to edit or delete a row (the table is append-only,
    # enforced by the model and by a database trigger).
    class RecordDecision < LsvMcp::Tool
      requires_scope 'decision_trail_write'
      writes_data!
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: false, open_world_hint: false)
      tool_name 'record_decision'
      description 'Append YOUR output for one round of a Translation Run to the Decision Trail (append-only: it can never ' \
                  'be edited or deleted, so get it right). The entry is recorded under your own bot name. Do not paste ' \
                  'verse text; refer to verses by book, chapter and verse. Cite only rule IDs that exist (R-HEB-014, WR-001). ' \
                  'Send a client_request_id (a unique string you make up per write, e.g. a UUID: other bots with your role share ' \
                  'your id space) and REUSE it if you retry: a retry returns the row you already wrote instead of creating a ' \
                  'duplicate. Output over ' \
                  "#{DecisionTrail::MAX_OUTPUT_CHARS} characters is rejected, never truncated. Returns the decision_id."
      input_schema(
        properties: {
          translation_run_id: { type: 'string', maxLength: 20, description: 'The run, e.g. "TR-001". It must be in_progress, rules_review or judge_review.' },
          round_number: { type: 'integer', minimum: 1, maximum: TranslationRun::MAX_ROUNDS, description: "The round of the run this output belongs to (1..#{TranslationRun::MAX_ROUNDS}, not ahead of the run's current round)." },
          output_type: { type: 'string', enum: DecisionTrail::OUTPUT_TYPES },
          output_text: { type: 'string', minLength: 1, maxLength: DecisionTrail::MAX_OUTPUT_CHARS, description: 'Your full output.' },
          rule_ids_cited: { type: 'array', items: { type: 'string', maxLength: 30 }, maxItems: 100,
                            description: 'IDs of the rules you referenced.' },
          confidence: { type: 'string', enum: DecisionTrail::CONFIDENCES, description: 'Where applicable.' },
          client_request_id: { type: 'string', minLength: 1, maxLength: 100,
                               description: 'Your own unique id for this write. Reuse the same id when retrying the same write; ' \
                                            'you then get the existing row back. Unique per run, bot and round.' }
        },
        required: %w[translation_run_id round_number output_type output_text],
        additionalProperties: false
      )

      # The full output is already stored in the Decision Trail; the audit log keeps its size only.
      def self.loggable_arguments(args)
        args.to_h.transform_keys(&:to_s).tap do |a|
          a['output_text'] = "[#{a['output_text'].to_s.length} chars]" if a.key?('output_text')
        end
      end

      def run(translation_run_id:, round_number:, output_type:, output_text:, rule_ids_cited: [], confidence: nil, client_request_id: nil)
        bot = connection.acting_as ||
              raise(Error, 'This connection has no role, so it cannot record decisions. Ask an LSV admin to put it in a bot group or set its role.')
        translation_run = TranslationRun.find_by(translation_run_id: translation_run_id.to_s.strip.upcase) ||
                          raise(Error, "Unknown translation run #{translation_run_id.inspect}.")
        if output_text.to_s.length > DecisionTrail::MAX_OUTPUT_CHARS
          raise Error, "output_text is too long (#{output_text.to_s.length} characters; the limit is #{DecisionTrail::MAX_OUTPUT_CHARS}). " \
                       'Nothing was recorded. Outputs are never truncated, so shorten it and send it again.'
        end

        entry = DecisionTrail.new(translation_run: translation_run, bot_name: bot, recorded_by: connection.name,
                                  round_number: round_number, output_type: output_type, output_text: output_text,
                                  rule_ids_cited: rule_ids_cited, confidence: confidence, client_request_id: client_request_id)
        entry.send(:normalize)

        # A retry (same run, bot, round and client_request_id) gets the row already written. Checked before the
        # run-status test, so a retry still succeeds after the run has moved on.
        if entry.client_request_id && (existing = existing_write(entry))
          return already_recorded(existing, entry)
        end

        unless translation_run.accepts_decision?(output_type)
          raise Error, "Translation run #{translation_run.translation_run_id} is #{translation_run.status}; decisions can only be recorded " \
                       "while it is #{TranslationRun::WORKING.join(', ')} (or an escalation entry once escalated)."
        end

        saved =
          begin
            DecisionTrail.transaction(requires_new: true) { entry.save } # savepoint: a lost race must not abort the call
          rescue ActiveRecord::RecordNotUnique
            existing = existing_write(entry) || raise
            return already_recorded(existing, entry)
          end
        unless saved
          # the validation lost a race too: the winner committed between our look-up and our insert
          existing = entry.client_request_id && existing_write(entry)
          return already_recorded(existing, entry) if existing

          raise Error, entry.errors.full_messages.to_sentence
        end

        { decision: GetDecision.present(entry), already_recorded: false, count: 1 }
      end

      private

      # Always read live: Rails' per-request query cache would hand back the first look-up's "nothing" even
      # after a racing duplicate has committed, and the retry would then fail instead of getting its row.
      def existing_write(entry)
        DecisionTrail.uncached do
          DecisionTrail.find_by(translation_run_id: entry.translation_run_id, bot_name: entry.bot_name,
                                round_number: entry.round_number, client_request_id: entry.client_request_id)
        end
      end

      def already_recorded(existing, entry)
        unless existing.same_output_as?(entry)
          raise Error, "client_request_id #{entry.client_request_id.inspect} was already used for a different output " \
                       "(#{existing.decision_id}). Use a new client_request_id for a new write; reuse one only to retry the same write."
        end

        existing.translation_run = entry.translation_run
        { decision: GetDecision.present(existing), already_recorded: true, count: 1 }
      end
    end
  end
end
