module LsvMcp
  # Builds the MCP server for one request, exposing only the tools whose data
  # group (scope) the GrokBotConnection is allowed to read.
  module Server
    TOOLS = [
      Tools::ListSources, Tools::ListBooks, Tools::GetVerses, Tools::SearchVerses, Tools::FindWordOccurrences,
      Tools::LookupDictionary, Tools::LookupName,
      Tools::SearchClaims, Tools::GetClaim, Tools::GetChallenge,
      Tools::GetVerseTranslations,
      Tools::GetBookBrief, Tools::GetCorpusSources, Tools::GetRule, Tools::ListRules,
      Tools::GetWorkflowRule, Tools::ListWorkflowRules,
      Tools::GetDecision, Tools::ListDecisions,
      Tools::RecordDecision,
      Tools::GetTranslationRun, Tools::ListTranslationRuns,
      Tools::UpdateTranslationRun, Tools::WriteFinalVerse
    ].freeze

    INSTRUCTIONS = <<~TEXT.freeze
      Access to LSV (Literal Scripture Verification) data. Every tool is read-only except three: record_decision appends your own output
      to the Decision Trail (append-only), update_translation_run changes a run's status and token counts, and the Manager's
      write_final_verse writes an approved run's final verse. Nothing can be deleted.
      Verse references use a source code (list_sources), a book code (list_books), a chapter and a verse,
      e.g. get_verses(source: "MT_WLC", book: "GEN", chapter: 1, verse_from: 1).
      Verse text is returned exactly as stored; GRK_SBLGNT and MT_WLC were imported verbatim from their source files
      and are not AI-generated. Quote verse text exactly as returned. Translations and reasonings are AI-generated.
      Book Briefs (get_book_brief) are maintained by LSV admins; always fetch the current one, never cache or reuse an old copy.
      Rules (get_rule, list_rules) apply only to their own corpus; never apply a rule to another corpus.
      Workflow Rules (get_workflow_rule, list_workflow_rules) define how the bots work together; fetch the ones for your bot name.
      Decision Trail (list_decisions, get_decision, record_decision): record only your own output; read other bots' outputs in the same run, but only for runs assigned to you (the Manager reads all). Send a client_request_id with each record_decision and reuse it when retrying.
      Translation Runs (get_translation_run, list_translation_runs, update_translation_run): runs hold no verse text; read verses with get_verses.
      Corpus Sources (get_corpus_sources) say which source editions each corpus may use; never mix sources across corpora.
    TEXT

    module_function

    def tools_for(connection)
      TOOLS.select { |tool| connection.scope?(tool.scope) }
    end

    def build(connection:, remote_ip:)
      MCP::Server.new(
        name: 'lsv',
        title: 'LSV',
        version: '1.0.0',
        instructions: INSTRUCTIONS,
        tools: tools_for(connection),
        server_context: { connection: connection, remote_ip: remote_ip }
      )
    end
  end
end
