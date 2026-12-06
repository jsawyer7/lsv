module LsvMcp
  module Tools
    # The ONE thing a bot may change on a Translation Run: the Manager records its outcome (status approved or
    # rejected) once the Judge has ruled. Bots cannot create or delete runs, move them through their other
    # statuses, change rounds, tokens, notes or assignments, or touch parent_run_id, the run type, corpus,
    # verse or source. All of that is the app's or an LSV admin's (dashboard).
    class UpdateTranslationRun < LsvMcp::Tool
      requires_scope 'translation_runs_write'
      writes_data!
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: false)
      tool_name 'update_translation_run'
      description 'MANAGER ONLY. Record the outcome of a Translation Run once it is complete: set its status to approved or ' \
                  'rejected. This is the only field a bot can change on a run. The run must be in judge_review and the Judge\'s ' \
                  'ruling for the run\'s current round must already be in the Decision Trail. Approved and rejected are final ' \
                  'for bots. Sending the outcome the run already has changes nothing and returns the run (safe to retry). ' \
                  'Every other change to a run (creating it, its other statuses, rounds, tokens, notes) is made by the app or ' \
                  'an LSV admin, not through MCP.'
      input_schema(
        properties: {
          translation_run_id: { type: 'string', maxLength: 20, description: 'e.g. "TR-001".' },
          status: { type: 'string', enum: TranslationRun::OUTCOMES, description: 'The outcome: approved or rejected.' }
        },
        required: %w[translation_run_id status],
        additionalProperties: false
      )

      def run(translation_run_id:, status:)
        bot = connection.acting_as ||
              raise(Error, 'This connection has no role, so it cannot update runs. Ask an LSV admin to put it in a bot group or set its role.')
        raise Error, "Only the Manager can record a run's outcome (you are #{bot})." unless bot == 'Manager'

        translation_run = TranslationRun.find_by(translation_run_id: translation_run_id.to_s.strip.upcase) ||
                          raise(Error, "Unknown translation run #{translation_run_id.inspect}.")

        result = translation_run.record_outcome!(status)
        translation_run.reload
        { translation_run: GetTranslationRun.present(translation_run, detail: true), already_recorded: result[:already_recorded], count: 1 }
      rescue TranslationRun::TransitionError, ActiveRecord::RecordInvalid => e
        raise Error, e.message
      end
    end
  end
end
