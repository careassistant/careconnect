# AI Prompt Audit Fixes — Design Spec

**Date:** 2026-04-25
**Branch:** `catalyst-ui-kit`
**Source:** Prompt audit of orchestrator + 5 sub-agents (19 items across 4 severity tiers)

---

## Background

A comprehensive prompt engineering audit of the Care Connect AI orchestration system identified 19 gaps across correctness, clarity, constraint enforcement, and failure handling. The system uses a Supervisor pattern: `Assistant::ChatAI` orchestrator delegates to five domain sub-agents (Conversational, Provider, Customer, Calendar, Commerce) via SubAgentTools. All 19 items are addressed in this spec.

---

## File Map

| Layer | Files |
|-------|-------|
| Critical bug fixes | `chat_ai.rb`, `commerce/chat_agent/tools.rb` |
| Routing restructuring | `chat_ai.rb` |
| Prompt consistency | `chat_ai.rb`, `customer/chat_agent.rb`, `provider/chat_agent.rb`, `calendar/chat_agent.rb`, `commerce/chat_agent.rb`, `calendar/sub_agent_tool.rb` |
| Cleanup | `base_tool.rb`, `plan_builder.rb` |

All changes are prompt text or Ruby constants/arrays — no behavior changes to tool logic, no database migrations, no API changes.

---

## Layer 1 — Critical Bug Fixes

### C1 — Unfullfilled status creates a permanent dead-end

**Problem:** Routing rule 4 says "If the last sub-agent returned unfullfilled, stop." Rule 5 only triggers fresh classification for `"done"`, `"idle"`, or no previous call — `"unfullfilled"` is absent. On every subsequent user message, rule 4 fires again, returning the stale unfullfilled response forever.

**Fix:** Add `"unfullfilled"` to rule 5's list of statuses that trigger fresh classification.

```diff
-5. If no sub-agent conversation is in progress (status from previous turn was "done",
-   "idle", or no previous tool call), classify the current user request and call the
-   correct sub-agent tool.
+5. If no sub-agent conversation is in progress (status from previous turn was "done",
+   "idle", "unfullfilled", or no previous tool call), classify the current user request
+   and call the correct sub-agent tool.
```

**Spec verification:** After a sub-agent returns `"unfullfilled"`, a subsequent unrelated user message must trigger fresh classification per rule 5. The orchestrator must NOT re-return the old unfullfilled response.

### C2 — VoidOrder tool exists but is not registered

**Problem:** The Commerce ChatAgent prompt describes a full void/cancel procedure with trigger keywords and required parameters. The `CAPABILITIES` constant includes `"cancel/void an order"`. But `void_order.rb` is missing from the tools array in `commerce/chat_agent/tools.rb`. Calling it would fail with an unavailable-tool error.

**Fix:** Add `VoidOrder.new(chat: chat)` to the tools array.

```diff
 [AddLineItem.new(chat: chat), VoidLineItem.new(chat: chat), FinalizeCheckout.new(chat: chat),
+ VoidOrder.new(chat: chat)
 ]
```

**Spec verification:** `Commerce::ChatAgent.tools` must include a `VoidOrder` instance. A tool call to `commerce--chat_agent--tools--void_order` must resolve to the registered tool.

### C3 — No escape from feedback/confirmation loops

**Problem:** Rule 2 says "forward to SAME sub-agent, do NOT re-classify, do NOT reinterpret." If a user says "never mind, show me the waiting list instead," their message is still forwarded to the sub-agent waiting for confirmation, which either misinterprets it or returns `"unfullfilled"` (triggering C1).

**Fix:** Add an escape clause to rule 2.

```diff
 2. Look at your last tool call result from a previous turn. If its status was "need feedback"
    or "waiting confirmation", forward the user's current message to that SAME sub-agent tool.
    Pass the user's exact message. Do NOT re-classify. Do NOT interpret or rephrase.
+   ESCAPE CLAUSE: If the user's message clearly signals a different intent (e.g., "cancel",
+   "never mind", "instead", "show me the waiting list"), disregard the pending feedback state
+   and re-classify per rule 5.
```

**Spec verification:** When a sub-agent is in "need feedback" state and the user sends a message containing "never mind" or "instead", the orchestrator must re-classify (rule 5) rather than forwarding to the same sub-agent.

---

## Layer 2 — Routing Rule Restructuring

### M4 — Unify terminology and add temporal scoping

**Problem:** Rules use "sub-agent", "tool call", and "sub-agent call" interchangeably. Only rules 1 and 2 have temporal qualifiers ("in this turn", "from a previous turn"); rules 3, 4, and 5 lack them.

**Fix:** Use a single term `domain sub-agent call` across all 6 rules. Add `DO NOT make another domain sub-agent call` to rules 3 and 4. Add temporal scoping to rules 3 and 4.

```diff
-3. If a multi-step workflow is in progress and a Customer or Professional sub-agent
-   returns "done" with a code, check if there is a pending Calendar action. If yes,
-   call the Calendar sub-agent immediately with the resolved code.
+3. If a multi-step workflow is in progress and a Customer or Professional domain
+   sub-agent call from this turn returned "done" with a code, check if there is a
+   pending Calendar action. If yes, call the Calendar sub-agent immediately with the
+   resolved code. DO NOT make another domain sub-agent call after Calendar.

-4. If the last sub-agent call returned status "unfullfilled", stop and return that
-   response to the user immediately. Do NOT re-route to another sub-agent or retry.
+4. If the last domain sub-agent call from a previous turn returned status "unfullfilled",
+   stop and return that response to the user immediately. Do NOT re-route to another
+   domain sub-agent or retry. DO NOT make another domain sub-agent call.
```

### H4 — Clarify Planner/RetryPlan vs domain sub-agents

**Problem:** The prompt uses "sub-agent" to mean domain sub-agents but never explicitly clarifies that the Planner and RetryPlan tools are NOT sub-agents. A model might apply sub-agent routing rules to planner results.

**Fix:** Add a clarification before the routing rules.

```
The Planner and RetryPlan tools are orchestration tools, NOT domain sub-agents.
Routing rules 1-6 below apply only to the five domain sub-agents
(Conversational, Provider, Customer, Calendar, Commerce).
```

### H1 — Walk-in trigger as ordinal cascade

**Problem:** The 4-condition AND gate (providers non-empty + waiting list empty + keyword match + exclusion keywords) has LLMs weighing the conditions differently. DeepSeek tends toward transient data, Mistral toward keywords. An ordinal cascade with explicit else clauses eliminates ambiguity.

**Fix:** Replace the AND gate with a numbered decision cascade.

```diff
-     Trigger walk-in ONLY when ALL of the following are true:
-     - The `available_providers_today` list has at least one entry, AND
-     - The `customer_waiting_list` is empty, AND
-     - The message contains "start session", "begin session", "start a session",
-       "walk in", or "walk-in" (case-insensitive), AND
-     - The message does NOT contain "enqueue", "queue", "add to queue", "add to
-       waiting list", or "put in queue".
+     Walk-in decision checklist — evaluate in order:
+     1. If the message contains "enqueue", "queue", "add to queue", "add to waiting
+        list", or "put in queue" → Queue-only workflow. Do NOT enter walk-in logic.
+     2. If the message does NOT contain "start session", "begin session", "walk in",
+        or "walk-in" (case-insensitive) → Not a walk-in. Route normally.
+     3. If the `available_providers_today` block is absent or empty → Not a walk-in.
+        Route to Calendar sub-agent via the regular start-session workflow.
+     4. If the `customer_waiting_list` block is present AND not empty → Not a walk-in.
+        Route to Calendar sub-agent via the regular start-session workflow.
+     5. All checks passed → Walk-in workflow.
```

### H2 — TOON block absence fallback

**Problem:** Multiple workflows instruct the model to "check the embedded TOON block FIRST" but the blocks are only present for new conversations with ≤20 items. When absent, the model has no fallback instructions.

**Fix:** Add a fallback note after the CUSTOMER CODE RESOLUTION section.

```
If a TOON block (available_providers_today, customer_waiting_list,
customer_in_session_list) is NOT present in your instructions, skip the
embedded-list lookup and route to the appropriate sub-agent directly.
```

### H3 — Queue-only Step 3 guard

**Problem:** Step 3 only mentions forwarding to the Customer sub-agent, but if the code was resolved via transient lookup in step 1 and Calendar was already called in step 2, there's nothing left to do. Step 3 implies an incomplete workflow.

**Fix:** Add a guard to step 3.

```diff
 Step 3 — Subsequent user replies:
 Forward to the Customer sub-agent (routing rule 2).
 When the sub-agent finally returns "done" with a Customer code, immediately
 call the Calendar sub-agent using the determined Calendar call template.
+If the Calendar sub-agent was already called in step 2 (because the Customer
+code was resolved via transient lookup), the workflow is FINISHED — do not
+re-enter it.
```

### M5 — Tie query_state to routing rules

**Problem:** The `query_state` explanation is standalone text not tied to any routing rule. The model must infer when to use `"initialise"` vs `"reply"`.

**Fix:** Replace the standalone explanation with rule-specific guidance.

```diff
-     - query_state values: use "initialise" to start a new sub-agent session (clears prior
-       context). Use "reply" for all subsequent turns forwarding messages to the same
-       sub-agent.
+     - query_state: use "initialise" when a domain sub-agent is being called for the first
+       time in a workflow (rules 0, 0b, 3, and 5). Use "reply" when forwarding a user's
+       message to a domain sub-agent that is already in progress (rule 2).
```

---

## Layer 3 — Prompt Consistency

### M1 — Calendar agent uses appended provider roster

**Problem:** `Calendar::SubAgentTool#find_sub_agent` appends `available_providers` TOON data to the Calendar agent's instructions, but the Calendar agent's prompt never references it. Its Provider-name failsafe says "ask for the code" without checking the appended roster.

**Fix:** Change the Calendar agent's Provider-name failsafe to leverage the appended data if present.

```
CONSTRAINT — Professional name without a code: If the request contains a Professional
NAME but no Profile code (a code starting with "P"):
- First, check the `available_providers` TOON block appended to your instructions.
  If the name matches an entry there (case-insensitive, partial match acceptable),
  use the code from that entry directly.
- Only if the name is absent from that block AND no code was provided, return status
  "need feedback" and ask: "Please provide the Profile code for [name]."
- Note: the orchestrator is expected to resolve Professional names to codes before
  calling this agent. This constraint is a failsafe for unexpected direct calls.
```

### M2 — Customer confirmation bypass

**Problem:** The bypass depends on the Customer agent's LLM recognizing natural language triggers ("do not ask for confirmation", "this is a walk-in"). If the LLM paraphrases rather than matching literally, it might still ask for confirmation.

**Fix:** Strengthen the rule to require exact phrase matching.

```
Exception: if the query contains the exact phrase "do not ask for confirmation" or
"this is a walk-in", skip confirmation and create immediately. Do NOT ask for
confirmation regardless of how many records were found.
```

### M3 — Unify date formatting rules

**Problem:** Calendar and Commerce sub-agents distinguish between TOON data (preserve ISO 8601 verbatim) and message text (human-readable). Customer and Provider sub-agents only have a generic "display dates in human readable format" rule with no TOON-vs-message distinction. If they reformat dates inside TOON data and ChatAI copies verbatim, the frontend receives non-ISO dates.

**Fix:** Replace the generic date rule in Customer and Provider sub-agents with the Calendar/Commerce pattern.

```diff
-     - Always display ISO 8601 dates in human readable format e.g. "January 1, 1990"
-       for dates and "January 1, 1990 at 2:30 PM" for datetimes
+     - In TOON data values, preserve ISO 8601 dates verbatim — never reformat them;
+       the frontend renders them as interactive time components
+     - In message text (conversational prose), display dates in human readable format
+       e.g. "January 1, 1990" for dates and "January 1, 1990 at 2:30 PM" for datetimes
```

**Files:** `customer/chat_agent.rb`, `provider/chat_agent.rb`

### M6 — Document Conversational agent's idle-based reset

**Problem:** `ConversationalSubAgentTool` only resets the agent after 30+ minutes of idle time, unlike all other SubAgentTools that reset unconditionally on `"initialise"`. The orchestrator has no awareness of this difference.

**Fix:** Add a note to the Conversational sub-agent description in the orchestrator prompt.

```
- Conversational sub-agent: greetings (hello, hi, thanks, how are you), casual
  conversation, general questions about capabilities, and today's activity reports.
  Note: the Conversational sub-agent maintains context across conversations and
  only resets after 30 minutes of idle time. The "initialise" query_state does
  not immediately reset its context.
```

### L1 — Provider unsupported operations fallback

**Problem:** The Provider description says "Search-only — creating or updating a Provider record is NOT supported" but doesn't say what to do when the user asks to create/update. The Provider agent returns `"unfullfilled"`, which triggers C1.

**Fix:** Add fallback guidance.

```diff
-     - Professional sub-agent: search/retrieve Professional records (profiles or "pro").
-       Search-only — creating or updating a Professional record is NOT supported.
+     - Professional sub-agent: search/retrieve Professional records (profiles or "pro").
+       Search-only — creating or updating a Professional record is NOT supported.
+       If the user asks to create or update a Professional, use the Conversational
+       sub-agent to explain that provider creation is not yet available.
```

### L4 — Remove redundant Commerce STOP rule

**Problem:** Three layers of STOP rules for Commerce: the Commerce ChatAgent's internal "ONE TOOL PER USER MESSAGE", the ChatAI's "COMMERCE RULE: STOP immediately", and rule 1 ("If you just called a sub-agent — STOP"). The ChatAI-level Commerce rule is redundant with rule 1.

**Fix:** Delete the COMMERCE RULE paragraph from `chat_ai.rb`. Rule 1 covers it identically. The Commerce ChatAgent's internal rule is retained as a defensive measure.

```diff
-     - COMMERCE RULE: When you call the Commerce sub-agent for any operation (add,
-       remove, or finalize), that call is the ONLY sub-agent call you make in that
-       turn. Whatever the Commerce sub-agent returns — success, failure, or any
-       status — STOP immediately and return its response to the user. Do not call
-       Commerce again. Do not call any other sub-agent. Do not infer that a
-       finalize step is needed because an add or remove succeeded. Finalization
-       requires an explicit user request in a separate message.
```

### L5 — Remove unused provider roster from Calendar SubAgentTool

**Problem:** `Calendar::SubAgentTool#find_sub_agent` appends `available_providers` TOON data to the Calendar agent but the Calendar agent never references it (the data is for the orchestrator only). With M1, the Calendar agent will check the data if present, so the append becomes purposeful.

**Resolution:** L5 is resolved by M1. The appended roster data now has a consumer (the Calendar agent's name-resolution failsafe). No removal needed.

---

## Layer 4 — Cleanup

### L2 — "Cancel" disambiguation note

**Problem:** The "cancel" disambiguation routes commerce-cancel to the Commerce sub-agent, but C2 was needed to register the void_order tool.

**Resolution:** L2 is resolved by C2. The disambiguation note is correct — void_order is now wired up. No change needed.

### L3 — PlanBuilder commerce terminal constraint

**Problem:** The PlanBuilder LLM is told commerce steps are always terminal but not why, which could lead to wasted plan-build cycles.

**Fix:** Add the reason to the planning prompt in `plan_builder.rb`.

```
Commerce steps are always terminal (no other step may declare a dependency on them)
because an order must be finalized before any downstream action can reference it.
```

### L6 — Remove dead RESULT_LIMIT constant

**Problem:** `BaseTool::RESULT_LIMIT = 20` is never referenced anywhere in the codebase.

**Fix:** Delete the constant from `base_tool.rb`.

```diff
- RESULT_LIMIT = 20
```

---

## Verification

### Per-layer verification

| Layer | Verification approach |
|-------|----------------------|
| Critical (C1-C3) | Unit/LLM specs: unfullfilled recovery, void_order registration, feedback escape |
| Routing (H1-H4, M4-M5) | LLM integration specs: walk-in cascade, TOON absence, query_state routing |
| Consistency (M1-M3, M6, L1, L4-L5) | Prompt inspection + LLM integration specs for date format, confirmation bypass |
| Cleanup (L2, L3, L6) | Code inspection: constant removed, constraint documented |

### Regression risk

All changes are text edits to prompts or simple Ruby constant/array changes. No tool logic, database schema, or API contracts are modified. The highest-risk change is the walk-in cascade (H1) which restructures the routing decision — this must be verified with both Mistral and DeepSeek LLM integration tests.

---

## Test Plan

1. **Existing spec suite** — `chat_ai_spec.rb`, `transient_instructions_spec.rb`, and shared examples `chat_ai_conversations.rb` must remain green for both Mistral and DeepSeek providers
2. **C1 regression spec** — conversation that receives unfullfilled then sends an unrelated message must route to the correct sub-agent (not re-return the stale response)
3. **C2 spec** — `Commerce::ChatAgent.tools` must include `VoidOrder`
4. **C3 spec** — conversation in "need feedback" state receiving "never mind, show me X" must re-classify
5. **H1 spec** — walk-in cascade: empty provider list routes to Calendar; non-empty waiting list routes to Calendar; non-walk-in keywords route normally
6. **Rerecord VCR cassettes** for affected LLM integration tests with both providers
