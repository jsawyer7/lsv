module LsvMcp
  module Tools
    # Bots may update only a run's status and token counts. They cannot create or delete runs,
    # change parent_run_id (or the run type, corpus, verse, source), set the round directly, or
    # edit notes or assignments. Everything else is an admin override on the dashboard.
    class UpdateTranslationRun < LsvMcp::Tool
      requires_scope 'translation_runs_write'
      writes_data!
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: false, open_world_hint: false)
      tool_name 'update_translation_run'
      description 'Move a Translation Run to its next status and/or report token usage. Status moves: queued->in_progress; ' \
                  'in_progress->rules_review; rules_review->judge_review or back to in_progress; judge_review->approved, ' \
                  'rejected (Judge only) or back to in_progress; any working status->escalated. Going back to in_progress ' \
                  'starts the next round; a run that would pass round 2 is escalated to Jeff automatically. Approved, ' \
                  'rejected and escalated runs are final for bots. Token usage is ADDED to the counts of the bot you ' \
                  'report for (yourself; only the Manager may report for another bot). Provide a status, tokens, or both.'
      input_schema(
        properties: {
          translation_run_id: { type: 'string', maxLength: 20, description: 'e.g. "TR-001".' },
          status: { type: 'string', enum: TranslationRun::STATUSES },
          input_tokens: { type: 'integer', minimum: 0, maximum: 100_000_000 },
          output_tokens: { type: 'integer', minimum: 0, maximum: 100_000_000 },
          token_bot: { type: 'string', enum: TranslationRun::BOT_NAMES,
                       description: 'Whose usage this is. Defaults to you; only the Manager may name another bot.' }
        },
        required: %w[translation_run_id],
        additionalProperties: false
      )

      def run(translation_run_id:, status: nil, input_tokens: nil, output_tokens: nil, token_bot: nil)
        bot = connection.bot_name.presence ||
              raise(Error, 'This connection is not assigned to a bot, so it cannot update runs. Ask an LSV admin to set its bot name.')
        tokens_given = !input_tokens.nil? || !output_tokens.nil?
        raise Error, 'Provide a status, token counts, or both.' if status.nil? && !tokens_given
        raise Error, 'token_bot needs input_tokens and/or output_tokens.' if token_bot && !tokens_given

        reporting_for = token_bot.presence || bot
        raise Error, "Only the Manager can report token usage for another bot (you are #{bot})." if reporting_for != bot && bot != 'Manager'

        translation_run = TranslationRun.find_by(translation_run_id: translation_run_id.to_s.strip.upcase) ||
                          raise(Error, "Unknown translation run #{translation_run_id.inspect}.")

        result = {}
        translation_run.add_tokens!(reporting_for, input_tokens: input_tokens, output_tokens: output_tokens) if tokens_given
        result = translation_run.advance_by_bot!(status, bot_name: bot) if status
        translation_run.reload
        out = { translation_run: GetTranslationRun.present(translation_run, detail: true), count: 1 }
        out[:auto_escalated] = true if result[:auto_escalated]
        out[:message] = "Round limit (#{TranslationRun::MAX_ROUNDS}) reached: the run was escalated to Jeff instead of starting another round." if result[:auto_escalated]
        out
      rescue TranslationRun::TransitionError, ActiveRecord::RecordInvalid => e
        raise Error, e.message
      end
    end
  end
end
