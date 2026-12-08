# LSV spec checklist (every line of every spec shared in this project)

How to read this: one row per spec line. **Status** is strict:

- ✅ **Implemented** and enforced by the app and/or the database, and covered by a test.
- ⚠️ **Partly**: the part that software can enforce is enforced and tested; the rest cannot be enforced by software (explained in the row).
- 🔀 **Deviation**: implemented differently from the literal spec on purpose (explained in the row).

Every ID below has a test named with the same ID in `test/spec/*_spec_test.rb`
(run them with `bin/rails test test/spec`). `test/spec/spec_traceability_test.rb` fails if a row has no test,
a test has no row, or a row uses a status other than the three above.

Cross-cutting guarantees used by many rows:

- **Versioned tables** (`book_briefs`, `corpus_sources`, `rules`, `workflow_rules`): unique `<id> + version`; one active row per id;
  never deleted and identity/content columns never updated (model **and** database triggers); an "update" inserts the next version.
- **Append-only** (`decision_trails`): database trigger rejects UPDATE / DELETE / TRUNCATE.
- **MCP**: every tool runs in a read-only transaction except three explicit write tools: `record_decision` (any bot with
  the write scope appends its own row), and the admin-granted `update_translation_run` (one field: the run's outcome) and
  `write_final_verse`. None can edit/delete anything else. Rules, Workflow Rules, Corpus Sources and Translation Runs are
  otherwise read-only over MCP; they are created and changed in the admin UI or by the app layer.
- **Bot groups** (section 7): permissions come from a group code (RL, TR ...) that every bot of a team inherits, or from the
  connection itself when it has no group. A connection's name is free text and carries no permission.
- **Writes by people**: only the admin dashboard, only users with role `admin`.
- **No caching**: every `/mcp` response (including errors) carries `Cache-Control: no-store`, no ETag, and answers are always live.

---

## 1. Book Briefs

| ID | Spec line | Status | Implementation / note |
|---|---|---|---|
| BB-1.1 | Create a table called "Book Briefs" in Jeff's existing database content tables, near Books and Canon Books. | ✅ | `book_briefs` table; admin menu item sits under **Data Tables** directly after Canon Books. |
| BB-1.2 | Store versioned book summaries that the Book Owner reads before writing a context note. | ✅ | Versioned rows; `get_book_brief` MCP tool (scope `book_briefs`) is how the Book Owner reads the active one. |
| BB-1.3 | Keep theology out of briefs. Include only literary, historical, and structural context about the book. | ⚠️ | Software cannot judge content. The admin form states the rule next to the text box; the MCP tool description repeats it. |
| BB-2.1 | book_brief_id: stable unique ID that never changes across versions, format BB-001. | ✅ | Auto-assigned `BB-001…`; format check; same id on every version; database trigger forbids changing it. |
| BB-2.2 | book_id: foreign key to the existing Books table. | ✅ | FK `book_briefs.book_id → books.id`. |
| BB-2.3 | corpus: Hebrew OT, Greek OT/LXX, Greek NT, or Quran. | ✅ | Model validation + database CHECK. |
| BB-2.4 | brief_text: store the full book summary text. | ✅ | `text` column; model stores it exactly (long, unicode). |
| BB-2.5 | version: integer, incremented each time the brief text changes. | ✅ | Integer, starts at 1, `publish_version!` inserts `version + 1`. |
| BB-2.6 | active: boolean. | ✅ | Boolean column, true only on the live version. |
| BB-2.7 | effective_date | ✅ | Required `date` column (NOT NULL + validation). |
| BB-2.8 | status: active, retired, or draft. | ✅ | Model validation + database CHECK; `active` must equal `status = 'active'` (CHECK). |
| BB-2.9 | updated_by: Jeff or an authorized admin. | ⚠️ | Stores the user (FK `users`) who saved it, and only role `admin` can save. There is no separate "Jeff" concept: Jeff is whichever admin user he signs in as. |
| BB-3.1 | Unique constraint on book_brief_id plus version. | ✅ | Unique index `(book_brief_id, version)`. |
| BB-3.2 | Never delete old rows. | ✅ | Model refuses; no admin delete route; no MCP tool; database trigger rejects DELETE/TRUNCATE. |
| BB-3.3 | When updated, insert a new row with next version, active = true; set previous version's active = false. | ✅ | `BookBrief#publish_version!` (admin "Edit"); retires the old row first so the one-active index holds. |
| BB-3.4 | Bots always query `WHERE book_brief_id = ? AND active = true`. | ✅ | `BookBrief.active_for`, used by `get_book_brief`; drafts and retired rows are never returned. |
| BB-3.5 | Index on active, book_id, corpus. | ✅ | Index `(active, book_id, corpus)`. |
| BB-4.1 | Let bots read Book Briefs through MCP, but never write. | ✅ | Read-only tool; read-only transaction; no write tool touches briefs. |
| BB-4.2 | Provide no MCP override path. | ✅ | No tool can create/update/retire/delete a brief (tool list is asserted). |
| BB-4.3 | Allow writes only through the admin dashboard, by Jeff or an authorized admin. | ✅ | Pundit `BookBriefPolicy` (admin only, destroy always denied); controller overrides authorize explicitly. |
| BB-5.1 | Route every read through MCP. | ✅ | The only non-admin route to briefs is `/mcp`. |
| BB-5.2 | Cache nothing on the Grokbot side. | ⚠️ | We cannot control the Bot's memory. Server side: `no-store` headers, no ETag, tool descriptions tell the Bot to re-fetch. |
| BB-5.3 | Keep the single source of truth in Jeff's software. | ✅ | Answers are read live from the database on every call (no server cache either). |

## 2. Corpus Sources

| ID | Spec line | Status | Implementation / note |
|---|---|---|---|
| CS-1.1 | Add "Corpus Sources" to the Governance section of the admin left menu, alongside Rules and Workflow Rules. | ✅ | Governance group lists Rules, Workflow Rules, Corpus Sources. |
| CS-1.2 | Bind each corpus to the specific source editions it may use, preventing bots from mixing corpora. | ⚠️ | Binding table + `get_corpus_sources`; **enforced** when a Translation Run is created (source must be actively bound to the run's corpus). The older read tools (`get_verses`, …) do not check bindings. |
| CS-2.1 | corpus_sources_id: stable unique ID, format CS-001. | ✅ | Auto `CS-001…`, format CHECK, immutable (trigger). |
| CS-2.2 | corpus: Hebrew OT, Greek OT/LXX, Greek NT, or Quran. | ✅ | Validation + CHECK. |
| CS-2.3 | source_id: foreign key to the existing Sources table. | ✅ | FK `corpus_sources.source_id → sources.id`. |
| CS-2.4 | active: boolean. | ✅ | Boolean; equals `status = 'active'`. |
| CS-2.5 | version: integer. | ✅ | Integer column, validated ≥ 1 and CHECKed in the database. |
| CS-2.6 | effective_date: date the row takes effect. | ✅ | Required `date` column (NOT NULL + validation). |
| CS-2.7 | status: active, retired, or draft. | ✅ | Validation + CHECK. |
| CS-3.1 | Unique constraint on corpus_sources_id plus version. | ✅ | Unique index `(corpus_sources_id, version)`. |
| CS-3.2 | Never delete old rows. | ✅ | Model, no route, no tool, trigger. |
| CS-3.3 | On update insert a new row, next version, active true; previous active false. | ✅ | `CorpusSource#publish_version!`. |
| CS-3.4 | Bots query `WHERE active = true AND corpus = ?`. | ✅ | `CorpusSource.active_for_corpus`, used by `get_corpus_sources`. |
| CS-3.5 | Add an index on active and corpus. | ✅ | Index `(active, corpus)`. |
| CS-4.1 | Bots may read through MCP but must never write. | ✅ | `get_corpus_sources` is read-only: it runs in a read-only transaction. |
| CS-4.2 | There is no MCP override path. | ✅ | No tool can change bindings. |
| CS-4.3 | Allow writes only through the admin dashboard, by Jeff or an authorized admin. | ✅ | `CorpusSourcePolicy`, admin only. |
| CS-5.1 | Route every read through MCP. | ✅ | Only `/mcp` outside the admin. |
| CS-5.2 | Do not cache anything on the Grokbot side. | ⚠️ | Server side only (see BB-5.2). |
| CS-5.3 | Keep the single source of truth in Jeff's software. | ✅ | Answers are read live from the database on every call. |

## 3. Rules (and the Governance menu)

| ID | Spec line | Status | Implementation / note |
|---|---|---|---|
| RU-1.1 | Add a new section "Governance" to the admin left menu, separate from the existing "Data Tables" section. | ✅ | Its own collapsible group in the sidebar. |
| RU-1.2 | Governance holds tables that control how translation work gets done, not source data. | ✅ | Contains only Rules, Workflow Rules and Corpus Sources; none of the Data Tables items. |
| RU-2.1 | Create a table called Rules within Governance. | ✅ | `rules` table; admin page under Governance. |
| RU-3.1 | rule_id: stable unique identifier that never changes across versions, format like R-HEB-014. | ✅ | `R-HEB-`/`R-LXX-`/`R-GNT-`/`R-QUR-` + number; auto-numbered per corpus or typed by hand; immutable (trigger). The LXX/GNT/QUR prefixes are our choice (spec only shows HEB). |
| RU-3.2 | rule_text: the full rule text. | ✅ | `text`, required. |
| RU-3.3 | corpus_scope: Hebrew OT, Greek OT (LXX), Greek NT, or Quran; rules must never be mixed across corpora. | 🔀 | The label is **"Greek OT/LXX"**, not "Greek OT (LXX)", to match Book Briefs, Corpus Sources and Workflow Rules (the other specs use that spelling and cross-table matching needs one spelling). "Never mixed" is enforced: the id's corpus code must match the scope, scope can't change between versions, `list_rules` returns one corpus. |
| RU-3.4 | version: integer, increments each time the rule text changes. | ✅ | `publish_version!`. |
| RU-3.5 | active: boolean. | ✅ | Boolean; equals `status = 'active'`. |
| RU-3.6 | effective_date: date the rule became active. | ✅ | Required `date` column (NOT NULL + validation). |
| RU-3.7 | status: e.g., active, retired, draft. | ✅ | active / retired / draft (CHECK). |
| RU-4.1 | Unique constraint on rule_id plus version; preserve full history; never delete old versions. | ✅ | Unique index, trigger-protected rows. |
| RU-4.2 | On update insert a new row with next version, active = true, previous active = false. | ✅ | `Rule#publish_version!`. |
| RU-4.3 | Bots always query `SELECT * FROM rules WHERE rule_id = ? AND active = true`. | ✅ | `Rule.active_for`, used by `get_rule`. |
| RU-4.4 | Index on active plus corpus_scope. | ✅ | Index `(active, corpus_scope)`. |
| RU-5.1 | Every read goes through MCP; nothing cached or stored on the Grokbot side; rules live in Jeff's software as the single source of truth. | ⚠️ | MCP-only reads and live answers are enforced; what the Bot keeps on its side cannot be controlled (see BB-5.2). |
| RU-5.2 | Writes happen only through the admin dashboard per Section 6. | ✅ | `RulePolicy` allows admins only; destroy is always denied. |
| RU-6.1 | Bots may read the Rules table through MCP but must never write to it. | ✅ | `get_rule`, `list_rules` read-only. |
| RU-6.2 | There is no MCP override path. | ✅ | No rule-changing tool. |
| RU-6.3 | All writes happen only through the admin dashboard by Jeff or an authorized admin. | ✅ | Admin only; no delete route. |
| RU-7.1 | Section 7 of this prompt repeats the Corpus Sources spec (see CS-1.1 … CS-5.3). | ✅ | Covered by the CS rows; the Governance menu holds all three tables "alongside" each other. |

## 4. Workflow Rules

| ID | Spec line | Status | Implementation / note |
|---|---|---|---|
| WR-1.1 | Add a table called "Workflow Rules" to the Governance admin menu section, alongside Rules. | ✅ | Governance group: Rules, Workflow Rules, Corpus Sources. |
| WR-1.2 | Use Workflow Rules to define how the LSV bots work together: routing, communication limits, Judge behavior. | ✅ | The data layer (categories + MCP read). The bots' own behavior is outside this software. |
| WR-2.1 | rule_id: stable ID, format WR-001; never changes across versions. | ✅ | Auto `WR-001…`, CHECK, immutable (trigger). |
| WR-2.2 | rule_text: the full rule text. | ✅ | Required `text` column (NOT NULL + validation). |
| WR-2.3 | category: routing, communication_limit, judge_behavior, escalation, manager_behavior. | ✅ | Validation + CHECK. |
| WR-2.4 | manager_behavior covers the Manager bot's operational rules (run IDs, routing verses, tracking status, logging token counts, packaging escalations). | ✅ | Category exists; the admin form explains it; the Manager reads its rules with `list_workflow_rules(applies_to: "Manager")`. |
| WR-2.5 | applies_to: bot name, or "all". | ✅ | Free text bot name (no bot list exists in the system); `all` is the reserved wildcard. |
| WR-2.6 | corpus_scope: Hebrew OT, Greek OT/LXX, Greek NT, Quran, or "all"; never mix corpora. | ✅ | Validation + CHECK; fixed per rule across versions; corpus filter returns that corpus plus `all` only. |
| WR-2.7 | version: integer. | ✅ | Integer column, validated ≥ 1 and CHECKed in the database. |
| WR-2.8 | active: boolean. | ✅ | Boolean = `status = 'active'`. |
| WR-2.9 | effective_date: date the rule takes effect. | ✅ | Required `date` column (NOT NULL + validation). |
| WR-2.10 | status: active, retired, or draft. | ✅ | Model validation + database CHECK; `active` must equal `status = 'active'`. |
| WR-3.1 | Unique constraint on rule_id plus version. | ✅ | Unique index `(rule_id, version)`. |
| WR-3.2 | Never delete old rows. | ✅ | Model, no route, no tool, trigger. |
| WR-3.3 | On update insert next version with active true; previous active false. | ✅ | `WorkflowRule#publish_version!`. |
| WR-3.4 | Bots query `WHERE active = true AND (applies_to = ? OR applies_to = 'all')`. | ✅ | `WorkflowRule.active_for_bot`, used by `list_workflow_rules`. |
| WR-3.5 | Index on active, category, corpus_scope. | ✅ | Index `(active, category, corpus_scope)`. |
| WR-4.1 | Bots may read through MCP but must never write. | ✅ | `get_workflow_rule` and `list_workflow_rules` run in read-only transactions. |
| WR-4.2 | There is no MCP override path. | ✅ | No tool changes workflow rules. |
| WR-4.3 | Allow writes only through the admin dashboard, by Jeff or an authorized admin. | ✅ | `WorkflowRulePolicy`. |
| WR-5.1 | Route every read through MCP. | ✅ | Only `/mcp` outside the admin. |
| WR-5.2 | Do not cache anything on the Grokbot side. | ⚠️ | Server side only (see BB-5.2). |
| WR-5.3 | Keep the single source of truth in Jeff's software. | ✅ | Answers are read live from the database on every call. |

## 5. Decision Trail

| ID | Spec line | Status | Implementation / note |
|---|---|---|---|
| DT-0.1 | Use ONE Decision Trail table, not separate tables per bot. | ✅ | Single `decision_trails` table. |
| DT-0.2 | bot_name (Lexicon, Book Owner, Translator, Rules Checker, Judge) and output_type (word_file, context_note, draft, review, ruling, escalation) distinguish each bot's contribution. | ✅ | Exactly those values (CHECK + validation). |
| DT-1.1 | Create the table "Decision Trail" in Operations. | ✅ | Admin page under the **Operations** menu group. |
| DT-1.2 | Store every bot's output per round of a Translation Run so any verse can be audited end to end. | ✅ | One row per output, tied to run, round and bot; admin run page shows the trail; the run points to its verse. |
| DT-2.1 | decision_id: stable ID, format DT-001. | ✅ | Auto `DT-001…`; CHECK; immutable. |
| DT-2.2 | translation_run_id: FK to Translation Runs. | ✅ | FK `decision_trails.translation_run_id → translation_runs.id`. |
| DT-2.3 | bot_name: Lexicon, Book Owner, Translator, Rules Checker, or Judge. | ✅ | CHECK; the role of the Bot's connection (its group's role, or its own), never taken from its input. |
| DT-2.4 | round_number: integer. | ✅ | Integer 1…2 and never ahead of the run's current round (follows the Translation Runs round cap). |
| DT-2.5 | output_type: word_file, context_note, draft, review, ruling, or escalation. | ✅ | Model validation + database CHECK; the MCP schema offers exactly these values. |
| DT-2.6 | output_text: the bot's full output. | ✅ | Stored exactly (unicode, newlines). Jeff's ruling: the 200,000-character cap is acceptable, and a write over it is **rejected with an error, never truncated** (checked by the JSON schema, the tool and the model; nothing is stored). |
| DT-2.7 | rule_ids_cited: the list of rule IDs the bot referenced. | ✅ | `varchar[]`; each id must exist in Rules or Workflow Rules. |
| DT-2.8 | confidence: high, medium, or low where applicable. | ✅ | Nullable column ("where applicable"); database CHECK on the three values. |
| DT-2.9 | created_at | ✅ | Set by the database; there is no `updated_at`. |
| DT-3.1 | Allow many Decision Trail rows per Translation Run, ordered by round and bot. | ✅ | `in_order` scope and `list_decisions`: round, then Lexicon → Book Owner → Translator → Rules Checker → Judge. |
| DT-3.2 | Store no verse text here. Keep it in Text Contents. | ✅ | Client clarification: this means the **final approved verse** is never stored here. Draft translations are stored only as audit records in `output_text`. No verse columns; the final verse lives only in `Text Contents.lsv_literal_reconstruction`, written by the Manager via `write_final_verse`. |
| DT-4.1 | Keep decision_id immutable. | ✅ | Read-only model + trigger. |
| DT-4.2 | Make the table append-only. | ✅ | Trigger rejects UPDATE/DELETE/TRUNCATE. |
| DT-4.3 | Never update or delete rows. | ✅ | As above; no admin edit route; no MCP edit/delete tool. |
| DT-5.1 | Let bots write their own outputs via MCP. | ✅ | `record_decision` (scope `decision_trail_write`, role from the connection). Append only: there is no edit or delete tool. |
| DT-5.2 | Let bots read other bots' outputs in the same run as the workflow requires. | ✅ | `list_decisions` / `get_decision` (scope `decision_trail`). Jeff's ruling (Dec 2026, replaces the earlier assigned-runs-only ruling): bots work together, so **every bot reads the whole Decision Trail of every run**. `assigned_bots` no longer limits reading; it is informational. |
| DT-5.3 | Never let a bot edit or delete another bot's row. | ✅ | No bot can edit or delete any row; a bot cannot write as another bot. |
| DT-6.1 | Route every read and write through MCP. | ✅ | The dashboard is read-only for the trail; bots use MCP only. |
| DT-6.2 | Cache nothing on the Grokbot side. | ⚠️ | Server side only (see BB-5.2). |
| DT-7.1 | (Jeff) Add client_request_id to the Decision Trail. | ✅ | Optional `varchar(100)` column and `record_decision` input (trimmed; blank counts as none). Shown in `get_decision`. |
| DT-7.2 | (Jeff) Unique constraint on (translation_run_id, bot_name, round_number, client_request_id). | ✅ | Unique index on exactly those columns, plus a model validation. Rows without an id never collide. |
| DT-7.3 | (Jeff) If a bot retries the same write, return the existing row instead of creating a duplicate; the table stays append-only without duplicate rows. | ✅ | `record_decision` returns the existing row with `already_recorded: true` (even after the run has moved on, and after a lost race). Same id with a different output is refused. |
| DT-8.1 | (Jeff) Before the Manager overwrites lsv_literal_reconstruction, save the previous value with text_content_id, old value, replaced_at and the translation_run_id that replaced it. | ✅ | `text_content_revisions`, written by `write_final_verse` in the same transaction as the overwrite (all or nothing). The first write and an identical rewrite save nothing. |
| DT-8.2 | (Jeff) Text Contents still holds only the current approved verse; the history is the record of earlier approved versions. | ✅ | No history columns on `text_contents`. `text_content_revisions` is append-only (trigger), and a verse with history cannot be destroyed. |

## 6. Translation Runs

| ID | Spec line | Status | Implementation / note |
|---|---|---|---|
| TR-1.1 | Add the menu option "Operations" to the VeriFaith admin left panel. | ✅ | Collapsible "Operations" group. |
| TR-1.2 | Within Operations, create the table "Translation Runs" for translation work. | ✅ | `translation_runs`; first item of Operations. |
| TR-1.3 | Give future non-translation bot work its own run types later. | ✅ | `run_type` is a single CHECK (`original`, `challenge`) that a later migration extends; nothing else assumes only two types. |
| TR-2.1 | translation_run_id: stable ID, format TR-001. | ✅ | Auto `TR-001…`, CHECK, immutable (trigger). |
| TR-2.2 | run_type: original or challenge. | ✅ | Model validation + database CHECK. |
| TR-2.3 | parent_run_id: nullable FK to translation_runs; required for challenges, pointing to the disputed run. | ✅ | Self FK; CHECK `(run_type = 'challenge') = (parent_run_id IS NOT NULL)`; challenge must match the parent's verse and corpus. |
| TR-2.4 | corpus: Hebrew OT, Greek OT/LXX, Greek NT, or Quran. | ✅ | Model validation + database CHECK; a challenge must match its parent's corpus. |
| TR-2.5 | text_content_id: FK to Text Contents. | ✅ | Foreign key `translation_runs.text_content_id → text_contents.id` (uuid, NOT NULL). |
| TR-2.6 | source_id: FK to Sources. | ✅ | FK; must be the verse's source and an active Corpus Sources binding for the corpus. |
| TR-2.7 | status: queued, in_progress, rules_review, judge_review, escalated, approved, or rejected. | ✅ | Model validation + database CHECK. The app moves runs along an allowed-moves table (`advance!`); admins can set any status. Over MCP only the Manager can set approved/rejected (see BA-2.1). |
| TR-2.8 | current_round: integer; maximum of 2 before escalating to Jeff. | ✅ | CHECK 1…2; the app's `advance!` starts round 2 when work goes back and escalates instead of a third round. Bots cannot change the round. |
| TR-2.9 | assigned_bots | ✅ | `varchar[]` of known bot names (CHECK). Set by admins. |
| TR-2.10 | token_counts: store per-bot usage. | ✅ | `jsonb` object keyed by bot: input_tokens, output_tokens, calls. Recorded by the app layer (`add_tokens!`) or an admin; bots read it but cannot report it. |
| TR-2.11 | started_at | ✅ | Set by `advance!` when a run first reaches in_progress. |
| TR-2.12 | completed_at | ✅ | Set when a run is approved or rejected (by the Manager's outcome or `advance!`). |
| TR-2.13 | created_by | ✅ | The admin who created it. |
| TR-2.14 | notes | ✅ | Free text edited by admins only; bots cannot write notes. |
| TR-3.1 | Point each run to one Text Contents row. | ✅ | `text_content_id` NOT NULL. |
| TR-3.2 | Have the Manager write the final approved verse to Text Contents.lsv_literal_reconstruction after Judge approval. | ✅ | `write_final_verse`: needs the admin-granted `verse_write` scope (no role required), run must be `approved` (the Manager records that once the Judge's ruling is in the Decision Trail), writes that one column only. |
| TR-3.3 | Never store verse text in Operations. | ✅ | Client clarification: means the **final approved verse** is never stored in an Operations table. Translation Runs hold metadata only (status, rounds, bots, token counts) and return a verse *reference*; the audit log stores length + digest only. Drafts are kept only as Decision Trail audit records. |
| TR-3.4 | Spec the Decision Trail table later. | ✅ | Built (section 5) and linked to runs. |
| TR-4.1 | Keep translation_run_id immutable. | ✅ | Model refuses a change and a database trigger rejects it. |
| TR-4.2 | Update the same row on status changes. | ✅ | Status moves update the row in place. |
| TR-4.3 | Create new rows for challenges via parent_run_id. | ✅ | A challenge is a new row pointing at the disputed run. |
| TR-5.1 | Let bots read and update status and token fields via MCP. | 🔀 | Jeff's ruling (Dec 2026): Translation Runs are **read-only** for bots (`get_translation_run`, `list_translation_runs`); the app layer moves runs and counts tokens. The one exception is a single field the Manager may update: the status, to approved or rejected (BA-2.1). |
| TR-5.2 | Never let bots delete runs or alter parent_run_id. | ✅ | No such tool; `parent_run_id` frozen by model and trigger; runs can't be deleted by anyone. |
| TR-5.3 | Allow admin overrides via the dashboard only. | ✅ | Admin edit page overrides status, round, assignments, tokens, timestamps, notes; identity fields stay fixed. Over MCP not even the Manager can change anything but the outcome. |
| TR-6.1 | Route every read through MCP. | ✅ | Bots read runs only via `/mcp`. |
| TR-6.2 | Cache nothing on the Grokbot side. | ⚠️ | Server side only (see BB-5.2). |

## 7. Bot access (Jeff's rulings, Dec 2026)

Not a spec document but the client's later instructions on who may read and write what over MCP, and how many bots get
their permissions. Each line is traceable like the rows above (tests in `test/spec/bot_access_spec_test.rb`).

| ID | Spec line | Status | Implementation / note |
|---|---|---|---|
| BA-1.1 | (Jeff) Governance (Rules, Workflow Rules, Corpus Sources) is read-only for bots. | ✅ | Scope `governance` has only read tools (`list_rules`, `get_rule`, `list_workflow_rules`, `get_workflow_rule`, `get_corpus_sources`); no MCP tool creates or changes them. |
| BA-1.2 | (Jeff) Translation Runs are read-only for bots. | ✅ | Scope `translation_runs` = `get_translation_run`, `list_translation_runs`. Bots cannot create, delete, move, re-round, count tokens or annotate a run. The only exception is BA-2.1. |
| BA-1.3 | (Jeff) The Decision Trail is write for bots, with no edit and no delete. | ✅ | `record_decision` appends the bot's own row; no tool edits or deletes; the table is append-only (model + database trigger). |
| BA-1.4 | (Jeff) Bots need to read everything, as they work together to get final answers. | ✅ | Every bot with `decision_trail` reads every run's whole trail (DT-5.2); Governance, runs, briefs and verses are readable by scope. |
| BA-2.1 | (Jeff) Make a single field available to MCP: update the run's status once it is complete. | ✅ | `update_translation_run` (scope `translation_runs_write`, granted by an admin to any group; no role required): status approved or rejected, only from `judge_review` and only once the Judge's `ruling` for the current round is in the Decision Trail. Repeating the same outcome is a harmless retry; nothing else about the run can be sent. |
| BA-2.2 | (Jeff) The app layer creates runs and otherwise moves them through their statuses. | ✅ | `TranslationRun#advance!` (allowed moves, rounds, escalation, started_at/completed_at) and `add_tokens!` for the app; admin dashboard overrides. No MCP tool calls them. |
| BA-3.1 | (Jeff) Many bots: do not align a bot name to the permission. | ✅ | A connection's `name` is free text and carries no permission. Permissions come from its group's (or its own) scopes; the role it speaks as comes from the group (or its own `bot_name`). |
| BA-3.2 | (Jeff) A coded prefix identifies the permission set: "RL - Rules Bot Team #1" and "#2" both inherit RL. | ✅ | `BotGroup` (code RL, TR ...; admin page *Bot Groups*). A connection picks a group and inherits its scopes and role at every request: a new team member needs nothing else, and editing the group changes every member at once. The group is a field, not parsed from the name, so a typo cannot grant access. |
| BA-3.3 | (Added) With teams, keep which bot wrote each Decision Trail row. | ✅ | `decision_trails.recorded_by` = the connection's name, set by the server (never an input), shown in `get_decision`, `list_decisions` and the dashboard. |
| BA-4.1 | (Jeff) Rules and Workflow Rules are not created via MCP; create them in the UI. | ✅ | Admin pages create and edit Rules and Workflow Rules; there is no MCP write tool for them. |
| BA-4.2 | (Jeff) UI records carry an active flag so previous rules are kept as history. | ✅ | Status active/draft on create; saving an edit inserts the next version and retires the previous active one; versions are never deleted, only the active one is served to bots. |
