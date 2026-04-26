---
name: CareConnect Agent Architecture
description: Orchestrator + domain sub-agent structure, tool contracts, status enum, and key prompt engineering constraints discovered during audit
type: project
---

ChatAI (mistral-small-latest) is the supervisory orchestrator with 7 tools: PlannerTool, RetryPlanTool, ConversationalSubAgentTool, Provider::SubAgentTool, Customer::SubAgentTool, Calendar::SubAgentTool, Commerce::SubAgentTool.

Sub-agents also run on mistral-small-latest (Calendar, Customer, Provider, Commerce). ConversationalAgent uses mistral-medium-2505.

Status enum shared across all agents: idle | need feedback | waiting confirmation | unfullfilled | done

**Transient data resolution pattern (implemented):**
Three TOON blocks are injected at session start via `TransientInstructions::ApplySystemPrompt`:
- `available_providers_today` — provider name + provider_code
- `customer_waiting_list` — customer name + customer_code + queue_id
- `customer_in_session_list` — customer name + customer_code + queue_id

Injection threshold: `COLLECTION_THRESHOLD_COUNT = 20` — blocks are ONLY injected when `record.count <= 20`. The threshold for waiting/in-session lists is checked against `Calendar::Event.list_today` total count (not per-list). When any list exceeds 20, ALL three waiting/in-session blocks are omitted together. The orchestrator prompt unconditionally instructs the model to "check the TOON block" with no fallback branch — a silent correctness hole.

Resolution hierarchy (applied in this order, soonest wins):
1. Code present in user message → use directly (CODE-AS-LABEL RULE)
2. Code/ID found unambiguously in transient TOON block → use directly, skip sub-agent
3. Ambiguous match or not found → call sub-agent as before

Queue ID for start-session comes from `customer_waiting_list`; for finish-session from `customer_in_session_list`. Both pass the queue_id directly in the Calendar query string (e.g. "start session WW9iE"). "new" keyword bypasses customer transient lookup entirely.

**PlannerTool threshold discrepancy:**
- Tool description shown to orchestrator: "3 or more independent sub-agent operations"
- ChatAI RULE 0 in prompt: "2 or more cross-domain operations"
These two contradict each other. The tool description is what the LLM sees when choosing tools; RULE 0 is what it sees when thinking about whether to use the planner. The practical effect: a 2-step plan (e.g. create provider + set up queue) won't match the tool description threshold but WILL match RULE 0 — the model may defer to the tool description and route sub-agents directly instead of using the planner.

**PlanBuilder prompt missing critical context:**
- No code format hints (C/P/Q prefixes) for the planner LLM to generate correct query strings
- Provider domain capability list only says "search/retrieve" — but Provider::ChatAgent::CAPABILITIES is a single-element array. The planner can correctly infer search-only.
- No cross-step output passing instructions — the planner generates `query` strings statically, but the PlanExecutor does NOT inject prior step results into subsequent step queries. Steps are run with their original static query. This is a code-level architectural gap that the prompt cannot solve alone.
- No partial failure behavior documented (pause-and-notify is handled in PlanExecutor code, but the planner LLM has no awareness of it)

**IntentRouter calendar_walk_in? regex:**
`!@message.match?(/#(?![PC])[A-Za-z0-9]{4,}/i)` — negates if ANY non-P, non-C hash code is present. Queue IDs start with Q, but the regex also matches #R..., #Z..., #T... codes, producing false positives. Should be `/#Q[A-Za-z0-9]{4,}/i` to only match actual Queue IDs.

**query_state "instruction" value:**
All SubAgentTool param descriptions list three values: "initialise, instruction, reply". The Ruby execute() methods only branch on "initialise" (to reset the sub-agent); "instruction" and "reply" are treated identically in code. The orchestrator prompt only documents "initialise" and "reply". The "instruction" label appears in param desc only — it is a dead value that serves no functional purpose. Low risk but creates confusion.

**Known orchestrator prompt bugs (ChatAI) — post round-2 audit:**
- Walk-in trigger still uses 4-condition AND gate (lines 170–174), NOT the ordinal cascade specified in round-1 H1 fix. The H1 fix was designed but not applied to the file.
- Round-1 C3 escape clause for feedback/confirmation loops was NOT applied. Rule 2 has no escape clause.
- Round-1 L1 Provider unsupported create/update fallback was NOT applied.
- Round-2 GAP-04 TOON block absence fallback (>20 items) was NOT applied. The prompt still unconditionally instructs the model to "check the TOON block."
- Round-2 GAP-05 customer/provider name disambiguation in walk-in was NOT applied.
- Round-2 GAP-11 Conversational 30-minute retention note was NOT applied.
- Round-2 H4 planner/RetryPlan "not a domain sub-agent" clarification was NOT applied.
- Round-1 M5 query_state rules tied to specific routing rules were NOT applied (still standalone text).
- Round-1 M6 Conversational idle-reset note in sub-agent description was NOT applied.

**Round-1 fixes that WERE applied:**
- C1: "unfullfilled" added to rule 5 status list (line 82 now reads "done", "idle", or no previous tool call — but "unfullfilled" is still absent! C1 may not be fully applied.)
- C3: escape clause - NOT applied
- H3: step 3 FINISHED guard present at line 205 (walk-in) but missing in queue-only step 3 path
- Walk-in keyword trigger present with PRECEDENCE RULE (lines 169–174)
- M2: partially applied — uses "any phrase" not "exact phrase"

**Confirmed NOT applied from round 2:**
- GAP-06: Queue tool toon data still commented out (queue.rb:55, start_session.rb:93)
- GAP-07: query_state not marked required: true on any SubAgentTool
- GAP-08: IntentRouter regex still `/#(?![PC])[A-Za-z0-9]{4,}/i` (not `/#Q[A-Za-z0-9]{4,}/i`)
- GAP-13: handle_terminal_halt still only checks %w[done unfullfilled] — "idle" not included
- CROSS-02 Ruby: "unfullfilled" double-L spelling still present in ALL Ruby files (halt calls, SUBAGENT_PROMPT, schema descriptions, handle_terminal_halt check string)
- GAP-01: PlannerTool description still says "3 or more" (not "2 or more")
- GAP-02/GAP-03: PlanBuilder planning_prompt has no code format conventions block, no self-contained query requirement
- GAP-15: Calendar queue-overview has no labeled section structure guidance
- CROSS-01: ConversationalAgent idle instruction exists (line 94) but is implicit, not explicit "set status to 'idle'"
- CROSS-03: Customer and Provider agents still have generic ISO 8601 date rule (no TOON-vs-message distinction)
- CROSS-04: Provider agent has no "do not ask for confirmation" preemptive note
- CROSS-05: Customer CAPABILITIES "update" entry lacks "requires the customer code" qualifier
- GAP-10: No inline comment on Customer SubAgentTool plain-string return
- L4 (redundant COMMERCE RULE): Still present in chat_ai.rb line 68
- L6 (RESULT_LIMIT = 20): Still present in base_tool.rb line 5

**Key tool contract facts:**
- `AddLineItem` tool returns `status: :done` on success (fixed from earlier bug). Failure paths use `:unfullfilled`.
- `FinalizeCheckout` returns `status: :done` on success.
- `VoidOrder` returns `status: :done` on success.
- `VoidLineItem` returns `status: :done` on success.
- `Queue` tool success path does NOT include toon data (commented out). Only returns `status: :done, message:`.
- `StartSession` tool success path does NOT include toon data (commented out). Only returns `status: :done, message:`.
- `FinishSession` tool success path does NOT include toon data (commented out). Only returns `status: :done, message:`.
- Customer::SubAgentTool does NOT use `handle_terminal_halt` — it returns raw JSON. Calendar and Commerce SubAgentTools DO use it (inject-then-halt pattern per ADR-0011).
- `WaitingList` tool rescue catches `RecordNotFound` but error message references `customer_name` instead of `customer_code` when a customer_code was the lookup param — minor string bug but not a NameError.
- Commerce ChatAgent prompt instructs to relay tool result "verbatim" but tools return JSON blobs for failure paths. The structured output schema forces the LLM to extract message from the JSON.
- `query_state` param on all SubAgentTools has no `required: true` — LLM can omit it; Ruby execute() will raise ArgumentError on `nil` if `query_state == "initialise"` check runs.

**ConversationalSubAgentTool reset_sub_agent! override:**
ConversationalSubAgentTool overrides reset_sub_agent! to only reset if the sub_agent has been idle for 30+ minutes. This means "initialise" from ChatAI does NOT reset Conversational if it was used within the past 30 minutes — the sub-agent carries prior context. This is intentional design but is undocumented in the prompt.

**Why:** These facts shape every prompt improvement recommendation — especially around status passthrough and tool failure handling.

**How to apply:** When writing or refining agent prompts, verify tool return shapes in the actual Ruby files before writing passthrough instructions.
