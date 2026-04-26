# AI Agent Prompt & Tool Fixes — Round 2 Design Spec

**Date:** 2026-04-25
**Branch:** `catalyst-ui-kit`
**Scope:** 20 gaps across orchestrator, all subagents, IntentRouter, and planning pipeline

---

## Background

A second prompt-engineering audit of the full multi-agent pipeline identified 20 gaps not covered by the previous round (2026-04-20). Gaps fall across three layers: Ruby tool bugs, prompt instruction text, and the planning-pipeline prompt and capabilities strings.

**Agent hierarchy audited:**

```
Assistant::ChatAI (orchestrator)
  ├── ConversationalSubAgentTool → ConversationalAgent
  ├── Provider::SubAgentTool     → Provider::ChatAgent (search-only)
  ├── Customer::SubAgentTool     → Customer::ChatAgent
  ├── Calendar::SubAgentTool     → Calendar::ChatAgent
  ├── Commerce::SubAgentTool     → Commerce::ChatAgent
  ├── PlannerTool                → PlanBuilder (LLM planning call)
  └── RetryPlanTool              → resumes paused plans
IntentRouter (pre-filter, bypasses ChatAI for high-confidence intents)
```

---

## Delivery: Three Layers

| Layer | Type | Gaps covered |
|-------|------|-------------|
| 1 | Ruby fixes | GAP-06, GAP-07, GAP-08, GAP-09, GAP-13, CROSS-02 (Ruby side) |
| 2 | Prompt-only | GAP-01, GAP-04, GAP-05, GAP-11, GAP-15, CROSS-01, CROSS-02 (prompt strings), CROSS-03, CROSS-04 |
| 3 | Planner/capabilities | GAP-02, GAP-03 (mitigation), GAP-10, GAP-12, CROSS-05 |

**Out of scope:** GAP-14 (plan synthesis framing — deterministic Ruby UX, not a prompt gap).

---

## Layer 1 — Ruby Fixes

### GAP-06: Restore Queue tool toon data

**File:** `app/domains/calendar/ai_agents/calendar/chat_agent/tools/queue.rb`

**Problem:** `on_queue_success` has the `data:` field commented out (line 55). The Calendar walk-in procedure calls Queue → reads `queue_id` from the toon result → calls StartSession. Without toon data, Calendar has no `queue_id` and walk-in two-step sessions are broken.

**Fix:** Uncomment the `data:` field in `on_queue_success`:

```ruby
data: { type: "queue", toon: "#{event.to_string_toon_queue}\n---\n#{updated_waiting_list}" }
```

**Spec:** New spec in `spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb`:
- Success response includes `data.toon` containing the event's queue ID
- Failure paths return `status: "unfulfilled"` (no toon)

---

### GAP-07 + GAP-09: Mark `query_state` required; remove dead "instruction" value

**Files:** `calendar/sub_agent_tool.rb`, `customer/sub_agent_tool.rb`, `conversational_sub_agent_tool.rb`

**Problem (GAP-07):** All three SubAgentTools declare `query_state` without `required: true`. A nil `query_state` silently bypasses `reset_sub_agent!`, carrying stale context into a new workflow.

**Problem (GAP-09):** All three param descriptions list three values: `"initialise, instruction, reply"`. `"instruction"` is dead — it has no distinct code path. It appears only in descriptions and confuses anyone reading them.

**Fix:** In all three SubAgentTools, change:
```ruby
param :query_state, desc: "query state: initialise, instruction, reply"
```
to:
```ruby
param :query_state,
  desc: "query state: use 'initialise' to start a new sub-agent session (clears prior context); " \
        "use 'reply' for all subsequent turns forwarding messages to the same sub-agent.",
  required: true
```

**Spec:** Update or create SubAgentTool specs — assert calling without `query_state` raises a tool validation error.

---

### GAP-08: Fix IntentRouter `calendar_walk_in?` regex

**File:** `app/domains/assistant/ai_agents/assistant/intent_router.rb:53`

**Problem:** The regex `!@message.match?(/#(?![PC])[A-Za-z0-9]{4,}/i)` uses a negative lookahead that excludes P and C codes but matches any other letter prefix (e.g., `#R2024`, `#TABC`), producing false positives that suppress MoE Calendar routing.

**Fix:** Replace with a positive match on the actual Queue ID format:
```ruby
!@message.match?(/#Q[A-Za-z0-9]{4,}/i)
```

**Spec:** `spec/ai_agents/assistant/intent_router_spec.rb`:
- Messages containing `#R...`, `#T...`, `#Z...` codes do NOT suppress walk-in detection
- Messages containing `#Q...` codes DO suppress walk-in detection

---

### GAP-13: Add "idle" to `handle_terminal_halt` terminal set

**File:** `app/domains/assistant/ai_agents/assistant/base_tool.rb`

**Problem:** `ConversationalAgent` returns `status: "idle"` for out-of-scope requests. `handle_terminal_halt` only checks for `"done"` and `"unfulfilled"` — `"idle"` falls through, returning a plain string instead of a clean halt signal.

**Fix:** Add `"idle"` to the terminal status set in `handle_terminal_halt` so it halts cleanly alongside `"done"` and `"unfulfilled"`.

**Spec:** `spec/ai_agents/assistant/base_tool_spec.rb` — assert `handle_terminal_halt` with `status: "idle"` halts cleanly.

---

### CROSS-02 (Ruby side): Fix `"unfullfilled"` → `"unfulfilled"` in all Ruby files

**Problem:** Every `halt({status: :unfullfilled ...})` call, the `ACTIVE_STATUSES` constant in `IntentRouter`, and `handle_terminal_halt` in `BaseTool` use the double-L misspelling. Consistent but wrong — a latent coordination risk if corrected piecemeal.

**Fix:** Coordinated find-and-replace across all Ruby files:
- All `status: :unfullfilled` → `status: :unfulfilled` in tool `halt()` calls
- `handle_terminal_halt` terminal set in `BaseTool` (the `"unfullfilled"` string check)
- All spec files asserting on this string (grep pattern: `unfullfilled`)

Note: `IntentRouter::ACTIVE_STATUSES` uses `"need_feedback"` / `"waiting_confirmation"` — it does not reference `"unfullfilled"` and is not in scope for this change.

**Scope:** Every `.rb` file under `app/domains/*/ai_agents/` and `spec/ai_agents/`.

---

## Layer 2 — Prompt-Only Changes

All changes are text edits to `instructions` blocks in `.rb` files. No logic changes.

### GAP-01: Align PlannerTool description threshold

**File:** `app/domains/assistant/ai_agents/assistant/planner_tool.rb`

**Problem:** Description says "3 or more independent sub-agent operations" but ChatAI's RULE 0 (already fixed in the previous round) says "2 or more cross-domain operations." Mistral reads the tool description when deciding whether to call it — a 2-domain request will skip the planner.

**Fix:** Update description to:
```
"Multi-domain workflow planner. Use when the request requires 2 or more cross-domain
operations that must execute sequentially, or a conditional multi-domain sequence that
cannot be expressed as the existing queue-by-name workflow (Customer → Calendar).
Example: 'Create Dr. Cruz, then set up her queue' → 2 domains, call planner."
```

---

### GAP-04: Transient TOON block fallback instructions

**File:** `app/domains/assistant/ai_agents/assistant/chat_ai.rb`

**Problem:** The orchestrator instructs the model to "check the TOON block" for `available_providers_today`, `customer_waiting_list`, and `customer_in_session_list` unconditionally. These blocks are only injected when record count ≤ 20. At production scale (>20 records), blocks are absent — the model silently treats absence as an empty list and skips sub-agent calls it should make.

**Fix:** Add a fallback sentence after each resolution section:

In the Provider name resolution section:
> "If the `available_providers_today` TOON block is NOT present in your instructions (omitted when the provider roster exceeds 20 entries), call the [Provider] sub-agent to resolve provider names — do NOT assume the list is empty."

In the Customer code resolution section:
> "If neither `customer_waiting_list` nor `customer_in_session_list` TOON blocks are present in your instructions (omitted when the session list exceeds 20 entries), always fall back to the [Customer] sub-agent for code resolution — do NOT assume the lists are empty."

---

### GAP-05: Walk-in provider/customer name disambiguation

**File:** `app/domains/assistant/ai_agents/assistant/chat_ai.rb`

**Problem:** When a walk-in message contains two person names and no provider code (e.g., "start session for Maria with Dr. Reyes"), there is no rule disambiguating which name is the customer and which is the provider. The customer name slot can be filled with the provider name.

**Fix:** Add after the SERVICE SLOT RULE note in the walk-in section:
> "PROVIDER NAME VS CUSTOMER NAME DISAMBIGUATION (walk-in): When the message contains two person names and no [Provider code], the first name is the [Customer] and the second name is the [Provider]. Example: 'start a session for Maria with Dr. Reyes' → Maria is the [Customer], Dr. Reyes is the [Provider]. Do NOT pass the [Provider]'s name to the [Customer] sub-agent."

---

### GAP-11: Document ConversationalSubAgentTool 30-minute reset window

**File:** `app/domains/assistant/ai_agents/assistant/chat_ai.rb`

**Problem:** `ConversationalSubAgentTool` overrides `reset_sub_agent!` so the agent is only reset if idle for 30+ minutes. The orchestrator prompt instructs `query_state: "initialise"` to clear prior context — but within 30 minutes the agent retains its history. The model has no awareness of this and may misattribute unexpected context to a routing error.

**Fix:** Add to the "How to call sub-agents" section:
> "Note: the Conversational sub-agent retains prior context if it was used within the past 30 minutes, even when `query_state: 'initialise'` is sent. This is intentional — it produces warmer, more coherent greetings within an active session window."

---

### GAP-12: Add commerce terminality to PlanBuilder planning prompt

**File:** `app/domains/assistant/ai_agents/assistant/plan_builder.rb`

**Problem:** The planning prompt's Rules section does not tell the planner LLM that commerce steps are always terminal. The Ruby `PlanBuilder#validate!` method raises `CommerceTerminalViolation` after the fact — the LLM should generate valid plans in the first place.

**Note:** This fix is implemented in Layer 3 as Block 3 of the enriched `planning_prompt` (see GAP-02 + GAP-03 section). It is listed here for traceability but no separate Layer 2 change is required.

---

### GAP-15: Calendar queue-overview response shape

**File:** `app/domains/calendar/ai_agents/calendar/chat_agent.rb`

**Problem:** The "Queue overview / status summary procedure" instructs the model to compile both list results into a single response but gives no structural guidance. Mistral-small produces inconsistently formatted combined views across calls.

**Fix:** Add a response structure note to the queue overview procedure:
> "Compile the results into a single response with two labelled sections: **Waiting** (from waiting_list) and **In Session** (from in_session_list). Present each section as a bullet list with one line per [Customer] showing their name and [Queue ID]. If a section is empty, show 'None'. Set status to 'done' and STOP."

---

### CROSS-01: Standardise "idle" status instruction in ConversationalAgent

**File:** `app/domains/assistant/ai_agents/assistant/conversational_agent.rb`

**Problem:** With GAP-13 fixed (idle now halts cleanly), the ConversationalAgent guidelines need an explicit, unambiguous instruction for out-of-scope requests. Current wording is implicit.

**Fix:** Update the Guidelines section to state clearly:
> "If the user asks for a domain action beyond the two tools above, set status to 'idle' and suggest what they can ask for. Do NOT attempt the action."

---

### CROSS-02 (prompt side): Fix `"unfullfilled"` → `"unfulfilled"` in all prompt strings

Every `instructions` block across all five agents that mentions `"unfullfilled"` is updated to `"unfulfilled"`. Coordinated with Layer 1's Ruby rename.

**Files:** `chat_ai.rb`, `calendar/chat_agent.rb`, `customer/chat_agent.rb`, `provider/chat_agent.rb`, `commerce/chat_agent.rb`, `conversational_agent.rb`.

---

### CROSS-03: Add TOON passthrough note to Customer and Provider agents

**Files:** `customer/chat_agent.rb`, `provider/chat_agent.rb`

**Problem:** Calendar and Commerce agents both have the ISO 8601 TOON preservation rule. Customer and Provider agents have no instruction about TOON data because they don't return it today. This creates an inconsistency and a gap if either agent is extended.

**Fix:** Add to each agent's output formatting guidelines:
> "In TOON data values, preserve ISO 8601 dates verbatim — never reformat them; the frontend renders them as interactive time components."

---

### CROSS-04: Add "do not ask for confirmation" preemptive note to Provider agent

**File:** `provider/chat_agent.rb`

**Problem:** Provider is search-only today, so no confirmation rule is needed. Calendar and Commerce both have explicit "do not ask for confirmation" rules. If Provider gains write operations, the default will be to confirm unless the rule is added.

**Fix:** Add to the output formatting guidelines as a preemptive one-liner:
> "Do NOT ask for confirmation before returning search results."

---

## Layer 3 — Planner & Capabilities

### GAP-02 + GAP-03 (mitigation): Enrich PlanBuilder planning prompt

**File:** `app/domains/assistant/ai_agents/assistant/plan_builder.rb`

**Problem (GAP-02):** Planning prompt has no knowledge of C/P/Q code formats or Calendar's Queue-first requirement. Planner LLM generates name-based Calendar queries that fail at runtime.

**Problem (GAP-03 mitigation):** PlanExecutor uses static query strings — prior step results are never injected. Prompt must compensate by instructing the planner to generate self-contained queries.

**Fix:** Replace the current `planning_prompt` body with an enriched version that adds three blocks after the capabilities list:

**Block 1 — Code format conventions:**
```
Code format conventions (use these when generating query strings):
- Customer codes start with "C" (e.g. C23NQ). Pass as: "Queue C23NQ with provider P5MX8."
- Provider codes start with "P" (e.g. P5MX8). Pass as: "start session Q9iE5 with P5MX8, service: haircut"
- Queue IDs start with "Q" (e.g. Q9iE5). Required for start_session and finish_session.
  If no Queue ID is known at plan time, include the customer name — the Calendar sub-agent
  will look up the Queue ID via the waiting list at runtime.
```

**Block 2 — Self-contained query requirement (GAP-03 mitigation):**
```
Generate query strings that are self-contained — include all user-provided names, codes,
and intent explicitly. Each step's query is sent to its sub-agent as-is; output from prior
steps is NOT automatically available to later steps.
```

**Block 3 — Commerce terminality (GAP-12):**
```
Commerce steps are ALWAYS terminal. No other step may declare a dependency on a commerce step.
```

---

### CROSS-05: Customer CAPABILITIES string

**File:** `app/domains/customer/ai_agents/customer/chat_agent.rb`

**Problem:** The `CAPABILITIES` constant lists `"update an existing record"`. PlanBuilder exposes this to the planner LLM verbatim. The planner generates update steps with name-only queries (e.g., "Update Jane Doe's email") that will return `need feedback` inside a plan step — which PlanExecutor marks as completed regardless of status.

**Fix:** Update the CAPABILITIES entry:
```ruby
"update an existing record (requires the customer code; a name alone is not sufficient — " \
"include the code explicitly if known)"
```

---

### GAP-10: Document Customer SubAgentTool terminal contract

**File:** `app/domains/customer/ai_agents/customer/sub_agent_tool.rb`

**Problem:** Customer SubAgentTool intentionally returns a plain string (not via `handle_terminal_halt`) to support the multi-step workflow where ChatAI reads the result and continues to Calendar. This contract is invisible — a developer could "fix" it and break multi-step routing.

**Fix:** Add a brief inline comment above the `execute` method:
```ruby
# Returns a plain string (not halt) intentionally — ChatAI reads this result
# and continues the multi-step workflow (e.g., Customer → Calendar). Do not
# wrap in handle_terminal_halt unless the multi-step routing path is also updated.
```

No behaviour change.

---

## Testing Summary

### Layer 1 — New or updated specs required

| Gap | Spec file | Assertions |
|-----|-----------|------------|
| GAP-06 | `spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb` (new) | Success includes `data.toon` with queue_id; failure returns `status: "unfulfilled"` |
| GAP-07 | Existing SubAgentTool specs | Omitting `query_state` raises validation error |
| GAP-08 | `spec/ai_agents/assistant/intent_router_spec.rb` | Non-Q hash codes don't suppress walk-in; `#Q...` codes do |
| GAP-13 | `spec/ai_agents/assistant/base_tool_spec.rb` | `handle_terminal_halt` with `status: "idle"` halts cleanly |
| CROSS-02 | All status-assertion specs | `"unfulfilled"` (single-L) throughout |

### Layer 2 — No new specs

Prompt text changes are covered by existing LLM integration specs (VCR cassettes). Any cassette asserting on `"unfullfilled"` status strings is updated as part of the CROSS-02 sweep. No cassette re-recording required — no behavioural changes, only clarifications.

### Layer 3 — One new spec

| Gap | Spec file | Assertions |
|-----|-----------|------------|
| GAP-02 + CROSS-05 | `spec/ai_agents/assistant/plan_builder_spec.rb` | Planning prompt includes code format section; Customer CAPABILITIES includes "requires the customer code" |

---

## Files Changed

| File | Layer | Change type |
|------|-------|-------------|
| `calendar/chat_agent/tools/queue.rb` | 1 | Ruby fix — restore toon data |
| `calendar/sub_agent_tool.rb` | 1 | Ruby fix — `query_state` required, remove dead value |
| `customer/sub_agent_tool.rb` | 1 | Ruby fix — `query_state` required, remove dead value |
| `assistant/conversational_sub_agent_tool.rb` | 1 | Ruby fix — `query_state` required, remove dead value |
| `assistant/intent_router.rb` | 1 | Ruby fix — regex |
| `assistant/base_tool.rb` | 1 | Ruby fix — idle terminal set |
| All tool files (`halt()` calls) | 1 | Ruby fix — spelling |
| `assistant/planner_tool.rb` | 2 | Prompt — description threshold |
| `assistant/chat_ai.rb` | 2 | Prompt — GAP-04, GAP-05, GAP-11, CROSS-02 |
| `calendar/chat_agent.rb` | 2 | Prompt — GAP-15, CROSS-02 |
| `customer/chat_agent.rb` | 2 | Prompt — CROSS-02, CROSS-03 |
| `provider/chat_agent.rb` | 2 | Prompt — CROSS-02, CROSS-03, CROSS-04 |
| `commerce/chat_agent.rb` | 2 | Prompt — CROSS-02 |
| `assistant/conversational_agent.rb` | 2 | Prompt — CROSS-01, CROSS-02 |
| `assistant/plan_builder.rb` | 3 | Prompt — GAP-02, GAP-03 mitigation, GAP-12 |
| `customer/chat_agent.rb` (CAPABILITIES) | 3 | Capabilities — CROSS-05 |
| `customer/sub_agent_tool.rb` (comment) | 3 | Documentation — GAP-10 |
| `spec/ai_agents/calendar/…/queue_spec.rb` | 1 | New spec |
| `spec/ai_agents/assistant/intent_router_spec.rb` | 1 | Updated spec |
| `spec/ai_agents/assistant/base_tool_spec.rb` | 1 | Updated spec |
| `spec/ai_agents/assistant/plan_builder_spec.rb` | 3 | New spec |
| All specs asserting `"unfullfilled"` | 1 | Spelling update |

---

## Delivery Notes

- **Branch:** `catalyst-ui-kit` (current)
- **Commits:** Three commits — one per layer
- **Staging:** Files staged only; user commits manually
- **VCR cassettes:** No re-recording needed; CROSS-02 spelling update applied to cassette fixture strings where present
