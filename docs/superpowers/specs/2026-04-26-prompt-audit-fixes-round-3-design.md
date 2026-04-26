# AI Agent Prompt & Tool Fixes — Round 3 Design Spec

**Date:** 2026-04-26
**Branch:** `catalyst-ui-kit`
**Scope:** Consolidated round-3 fixes — all unimplemented round-1/round-2 items + 24 new audit findings + 1 structural fix

---

## Background

A third audit of the AI agent pipeline (2026-04-26) confirmed two facts:

1. **Round-1 (`2026-04-25-ai-prompt-audit-fixes-design.md`) was never shipped** — only 1 of 19 items partially applied (H3 walk-in path).
2. **Round-2 (`2026-04-25-prompt-audit-fixes-round-2-design.md`) was never shipped** — 0 of 20 items applied.

The audit also identified **24 new gaps** not covered by either prior spec, including critical runtime bugs (undefined variable in a rescue clause, missing tool registration, missing toon data on three Calendar tools) and structural gaps (PlanExecutor unconditionally marks every step `:completed`).

Round-3 consolidates the unimplemented prior work plus the new findings into a single deliverable. It supersedes both prior specs as the source of truth.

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
PlanExecutor (Ruby orchestration of plan steps)
IntentRouter (deterministic pre-filter, bypasses ChatAI for high-confidence intents)
```

---

## Delivery: Three Layers, One Commit

| Layer | Type | Items |
|-------|------|------|
| 1 | Ruby fixes | 12 items |
| 2 | Prompt-only fixes | 24 items |
| 3 | Planner / capabilities | 5 items |

All three layers ship in **a single atomic commit** (per round-3 cadence decision). The atomic `unfullfilled` → `unfulfilled` rename touches all three layers and must land together.

Each item below is tagged with its priority tier (Critical / High / Medium / Low) so ship-readiness signal is preserved despite layer-style organization.

**Out of scope:** GAP-14 (plan synthesis framing — deterministic Ruby UX concern), CROSS-D (PlanExecutor tenant context in background jobs — separate investigation), NEW-PROV-01 (commented-out Provider write tools — feature work, not a fix), NEW-CONV-02 (personality month-index integrity — code review item).

---

## Layer 1 — Ruby Fixes

### 1.1 — Register `VoidOrder` in Commerce tools array [Critical]

**Source:** Round-1 C2; Round-3 R1
**File:** `app/domains/commerce/ai_agents/commerce/chat_agent/tools.rb`

**Problem:** The `VoidOrder` tool file exists at `commerce/chat_agent/tools/void_order.rb` and the Commerce agent's prompt describes a void-order procedure. The tools array (lines 9–13) does not include it. Any user request to void an order produces an unavailable-tool error.

**Fix:**
```ruby
[AddLineItem.new(chat: chat),
 VoidLineItem.new(chat: chat),
 FinalizeCheckout.new(chat: chat),
 VoidOrder.new(chat: chat)]
```

**Spec:** Update `spec/ai_agents/commerce/chat_agent/tools_spec.rb` (or equivalent) to assert `VoidOrder` is present in the returned tools array.

---

### 1.2 — Restore Queue tool toon data [Critical]

**Source:** Round-2 GAP-06; Round-3 R2
**File:** `app/domains/calendar/ai_agents/calendar/chat_agent/tools/queue.rb:55`

**Problem:** The `data:` field in `on_queue_success` is commented out. The Calendar agent's walk-in procedure depends on reading the queue ID from this toon block to call StartSession in step 2. Currently every walk-in fails or hallucinates a queue ID at step 2.

**Fix:** Uncomment the `data:` field:

```ruby
data: { type: "queue", toon: "#{event.to_string_toon_queue}\n---\n#{updated_waiting_list}" }
```

**Pre-edit verification:** Confirm `updated_waiting_list` helper exists on the Base class (`calendar/chat_agent/tools/base.rb` or the appropriate parent). If absent, add it before uncommenting the consumer.

**Spec:** New or updated `spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb` asserting the success response includes `data.toon` containing the event's queue ID.

---

### 1.3 — Restore StartSession tool toon data [High]

**Source:** Round-3 NEW-CAL-02
**File:** `app/domains/calendar/ai_agents/calendar/chat_agent/tools/start_session.rb:93`

**Problem:** Same pattern as 1.2. The Calendar agent prompt says "the start_session tool already returns the updated waiting list — use that data directly." The data is commented out, making the prompt instruction false.

**Fix:** Uncomment the `data:` field returning the updated lists, mirroring the Queue pattern.

**Spec:** Update `spec/ai_agents/calendar/chat_agent/tools/start_session_spec.rb` asserting success response includes the updated waiting list in `data`.

---

### 1.4 — Restore FinishSession tool toon data [High]

**Source:** Round-3 NEW-CAL-03
**File:** `app/domains/calendar/ai_agents/calendar/chat_agent/tools/finish_session.rb:64`

**Problem:** Same pattern. The agent prompt promises "use that data directly" — there is no data.

**Fix:** Uncomment the `data:` field returning both the updated in-session and waiting lists.

**Spec:** Update `spec/ai_agents/calendar/chat_agent/tools/finish_session_spec.rb` asserting success response includes both lists in `data`.

---

### 1.5 — Fix InSessionList undefined `profile_code` in rescue clause [Critical]

**Source:** Round-3 NEW-CAL-04
**File:** `app/domains/calendar/ai_agents/calendar/chat_agent/tools/in_session_list.rb:22`

**Problem:** The `rescue ActiveRecord::RecordNotFound` clause references `profile_code`, an undefined local. The method signature uses `customer_code`. Any RecordNotFound from this tool raises `NameError: undefined local variable or method 'profile_code'`, masking the original error.

**Fix:**
```ruby
rescue ActiveRecord::RecordNotFound
  "Failure: #{Customer.t(:code)} #{customer_code} does not exist"
end
```

(Also fix the typo "does not exists" → "does not exist".)

**Spec:** New `spec/ai_agents/calendar/chat_agent/tools/in_session_list_spec.rb` (or update existing) asserting that calling the tool with a nonexistent code returns the failure string and does not raise NameError.

---

### 1.6 — Fix WaitingList rescue customer_name reference [Medium]

**Source:** Round-3 NEW-CAL-05
**File:** `app/domains/calendar/ai_agents/calendar/chat_agent/tools/waiting_list.rb:20`

**Problem:** The rescue clause references `customer_name` in the failure message, but the lookup is by `customer_code`. The error message embeds a possibly-nil name where the user expected to see the code they passed.

**Fix:** Use `customer_code` in the failure message string. Verify by reading the method signature for the actual variable name.

**Spec:** Update `spec/ai_agents/calendar/chat_agent/tools/waiting_list_spec.rb` asserting RecordNotFound message contains the customer_code value.

---

### 1.7 — Add `idle` to `handle_terminal_halt` terminal status set [High]

**Source:** Round-2 GAP-13; Round-3 R4
**File:** `app/domains/assistant/ai_agents/assistant/base_tool.rb:85`

**Problem:** `handle_terminal_halt` halts the parent chat only on `%w[done unfullfilled]`. When `ConversationalSubAgentTool` returns `status: "idle"` (signal that the request is out of scope), the tool returns the response as a plain string and the orchestrator's chat does not halt. The orchestrator calls `complete` again, the model returns the same idle response, and Mistral-small enters an infinite loop.

**Fix:**
```ruby
if %w[done unfulfilled idle].include?(parsed["status"])
```

(Note `unfulfilled` here reflects the rename in 1.9 — both edits land in the same diff.)

**Spec:** Update `spec/ai_agents/assistant/base_tool_spec.rb` asserting `handle_terminal_halt` halts on each of `done`, `unfulfilled`, `idle` and does not halt on other statuses.

---

### 1.8 — Customer Create/Update return `:unfulfilled` on validation failure [High]

**Source:** Round-3 NEW-CUST-01, NEW-CUST-03; Round-3 R7
**Files:** `app/domains/customer/ai_agents/customer/chat_agent/tools/create.rb:37`, `update.rb:33`

**Problem:** Both Create and Update halt on validation failure with `status: :done, message: "Failure: ..."`. The orchestrator and PlanExecutor cannot distinguish a successful create from a failed one by status alone. In planned multi-step workflows, this causes silent progression with bad input (failed create → orchestrator/executor continues → Calendar called with nil customer code).

**Fix:** Replace `status: :done` with `status: :unfulfilled` on validation failure paths in both tools:
```ruby
halt({status: :unfulfilled, message: "Failure: #{record.errors.full_messages.to_sentence}"}.to_json)
```

**Dependency:** This fix only delivers full value when paired with 1.10 (PlanExecutor structural fix). Without 1.10, PlanExecutor still marks the failed step `:completed` and advances. Both must ship together.

**Spec:** Update `spec/ai_agents/customer/chat_agent/tools/create_spec.rb` and `update_spec.rb` asserting validation failure returns parsed `status: "unfulfilled"`.

---

### 1.9 — Atomic `unfullfilled` → `unfulfilled` rename (Ruby side) [High]

**Source:** Round-2 CROSS-02 (Ruby side); Round-3 R11 (Ruby side); Round-3 CROSS-A
**Files:** All Ruby files in `app/` and `spec/` containing the misspelled token.

**Problem:** The codebase uses `unfullfilled` (double-L) consistently — in `halt()` calls, schema descriptions, the `handle_terminal_halt` whitelist, `SUBAGENT_PROMPT` constants, RetryPlanTool. The misspelling is internally consistent today, but if Mistral writes the correct English spelling `unfulfilled`, the halt check fails and the loop continues. Model training data uses the correct spelling; the runtime contract uses the wrong spelling. This is a coordination risk between training data and runtime behavior.

**Fix:** Single atomic rename across:
- All `halt()` calls returning `status: :unfullfilled` → `:unfulfilled`
- All schema description strings containing `"unfullfilled"`
- `handle_terminal_halt` status whitelist (combined with 1.7 above)
- `SUBAGENT_PROMPT` constant on `Assistant::BaseAgent` (or wherever defined)
- RetryPlanTool descriptions and any tool description that uses the term
- All RSpec specs asserting on the literal string `"unfullfilled"`

**Pre-merge verification:**
```sh
grep -rn 'unfullfilled' app/ spec/   # must return 0 hits
grep -rn ':unfullfilled\b' app/ spec/   # must return 0 hits
```

**Spec:** No new specs; existing specs that match on `"unfullfilled"` are updated to the correct spelling in the same diff.

---

### 1.10 — PlanExecutor structural fix: branch on response status [High, structural]

**Source:** Round-3 NEW-PLAN-02
**File:** `app/domains/assistant/ai_agents/assistant/plan_executor.rb:70`

**Problem:** `PlanExecutor#run` unconditionally calls `@plan.mark_step!(step["id"], status: :completed, result: content)` after every sub-agent tool execution. There is no inspection of the response's `status` field. A sub-agent returning `unfulfilled` (failure) or `need feedback` (incomplete) is treated identically to `done`, and the plan advances to the next step with bad input. This silently masks failures.

**Fix:** Parse the response JSON and branch on the `status` field:

```ruby
parsed = JSON.parse(content) rescue {}
case parsed["status"]
when "done"
  @plan.mark_step!(step["id"], status: :completed, result: content)
when "unfulfilled"
  @plan.mark_step!(step["id"], status: :failed, result: content)
  @plan.pause!  # or equivalent — see existing Plan state machine
  break
else
  # need feedback, idle, or any other non-terminal
  @plan.mark_step!(step["id"], status: :paused, result: content)
  @plan.pause!
  break
end
```

Exact method names (`pause!`, status enums) must match the existing Plan model's API — verify before implementing. Consult `app/domains/assistant/models/assistant/plan.rb` (or equivalent) for the actual state machine.

**Spec:** New or extended `spec/ai_agents/assistant/plan_executor_spec.rb` covering all three branches:
- `status: "done"` → step marked `:completed`, plan advances
- `status: "unfulfilled"` → step marked `:failed`, plan paused, no further steps execute
- `status: "need feedback"` (or any other) → step marked `:paused`, plan paused, no further steps execute

---

### 1.11 — Move `RESULT_LIMIT` constant to its actual consumer [Low]

**Source:** Round-1 L6; Round-3 NEW-PROV-02
**Files:** `app/domains/assistant/ai_agents/assistant/base_tool.rb:5` (remove), `app/domains/provider/ai_agents/provider/chat_agent/tools/find.rb` (add + use)

**Problem:** `RESULT_LIMIT = 20` is defined on `BaseTool` but is consumed only by `Provider::Find` at `find.rb:43`. Its presence on `BaseTool` implies a base default that doesn't exist; removing it without updating the consumer raises `NameError`.

**Fix:**
1. Remove `RESULT_LIMIT = 20` from `base_tool.rb:5`.
2. Add `PROVIDER_FIND_LIMIT = 20` (frozen by convention) to `provider/chat_agent/tools/find.rb` near the top of the class.
3. Update `find.rb:43` to use `PROVIDER_FIND_LIMIT`.

---

### 1.12 — Fix IntentRouter walk-in regex [Medium]

**Source:** Round-2 GAP-08; Round-3 R9
**File:** `app/domains/assistant/ai_agents/assistant/intent_router.rb:54`

**Problem:** The `calendar_walk_in?` check uses regex `/#(?![PC])[A-Za-z0-9]{4,}/i` to detect a non-Provider, non-Customer hash code in the message. The intent is to match Queue codes (`#Q...`). The current regex matches ANY hash code that doesn't start with P or C (so `#R...`, `#T...`, `#Z...` etc. all match), producing false positives that suppress MoE Calendar routing for messages containing unrelated hash codes.

**Fix:** Restrict the regex to specifically match Queue codes:

```ruby
!@message.match?(/#Q[A-Za-z0-9]{4,}/i)
```

**Spec:** Update `spec/ai_agents/assistant/intent_router_spec.rb` with cases:
- Message with `#Q...` code → walk-in path bypassed (regex matches)
- Message with `#P...` code → walk-in path bypassed (Provider code)
- Message with `#C...` code → walk-in path bypassed (Customer code)
- Message with `#R...` or other hash codes → walk-in path triggered (no longer false-positive)
- Message with no hash code → walk-in path triggered as today

**Pre-merge verification:**
```sh
grep -rn 'RESULT_LIMIT' app/ spec/   # only PROVIDER_FIND_LIMIT references should remain
```

**Spec:** Existing `spec/ai_agents/provider/chat_agent/tools/find_spec.rb` continues to pass with the renamed constant.

---

## Layer 2 — Prompt-only Fixes

All Layer 2 changes are heredoc-embedded strings in agent files. RuboCop must run clean post-edit.

### 2.A — `assistant/chat_ai.rb` (orchestrator) — 13 fixes

#### 2.A.1 — Rule 5 includes `unfulfilled` status [High]

**Source:** Round-1 C1; Round-3 R5; NEW-ORCH-01

Routing rule 5 currently lists `"done"`, `"idle"`, or no previous tool call. After the user receives an `unfulfilled` status (e.g., search returned no results) and sends a new message, rule 4 fires and returns the stale unfulfilled response — permanent dead-end.

Change rule 5 to:
> If no sub-agent conversation is in progress (status from previous turn was `"done"`, `"idle"`, `"unfulfilled"`, or no previous tool call), …

#### 2.A.2 — Escape clause in rule 2 [Medium]

**Source:** Round-1 C3; Round-3 R8

Add to rule 2:
> ESCAPE CLAUSE: If the user's message clearly signals a different intent (e.g., "cancel", "never mind", "instead", "actually"), disregard the pending feedback state and re-classify per rule 5.

#### 2.A.3 — TOON block absence fallback [Medium]

**Source:** Round-2 GAP-04; Round-3 R10

Transient instruction injection suppresses TOON blocks when total records exceed 20. Without a fallback, the model treats absent blocks as empty lists and skips sub-agent calls. Add after each TOON block reference:
> If the corresponding TOON block is absent, do NOT assume the list is empty. Call the appropriate domain sub-agent to retrieve the data.

#### 2.A.4 — Walk-in ordinal cascade [High]

**Source:** Round-1 H1

Replace the AND-gated walk-in conditions at lines 170–174 with a cascading evaluation: each ordinal condition is evaluated independently; the first match wins. (Verify exact line numbers when editing — line numbers may shift as the file grows.)

#### 2.A.5 — Step 3 queue-only guard [High]

**Source:** Round-1 H3 (partial application earlier; complete in this commit)

Add to step 3 of the queue-only path (around line 149):
> If the previous step is FINISHED or the workflow has already completed for this turn, do not re-enter the workflow. Return the existing result.

#### 2.A.6 — Planner/RetryPlan are not domain sub-agents [Medium]

**Source:** Round-1 H4

Add a clarification block above the routing rules:
> Note: PlannerTool and RetryPlanTool are orchestration helpers, NOT domain sub-agents. Routing rules 1–5 apply only to domain sub-agents (Customer, Provider, Calendar, Commerce, Conversational).

#### 2.A.7 — Unified terminology [Medium]

**Source:** Round-1 M4

Replace mixed "sub-agent / agent / tool" terminology with the single term "domain sub-agent call" throughout the orchestrator instructions. Apply consistently in routing rules and capability descriptions.

#### 2.A.8 — `query_state` tied to specific routing rules [Medium]

**Source:** Round-1 M5

Move the `query_state` explanation from the standalone block at line 91 into the bodies of routing rules 2 and 4 where it actually applies. Each rule should state: "When calling, set `query_state: 'initialise'` to start a new sub-agent session, or `'reply'` for subsequent turns of an existing session."

#### 2.A.9 — Walk-in customer/provider name disambiguation [Medium]

**Source:** Round-2 GAP-05; Round-3 R15

When the user says "start a session for Maria with Dr. Reyes", the orchestrator must distinguish which name is the customer and which is the provider. Add explicit pattern guidance: customer names follow phrases like "for", "queue", "register"; provider names follow "with", "by", "see Dr.".

#### 2.A.10 — Multi-name walk-in interleaving [Medium]

**Source:** Round-3 NEW-ORCH-04

When both customer name and provider name are present and neither is in the transient roster (so both need sub-agent resolution), specify the order: resolve Customer code first, then resolve Provider code, then call Calendar. Do not call Calendar before both codes are obtained.

#### 2.A.11 — Billing fallback handled by orchestrator [Low]

**Source:** Round-3 NEW-ORCH-05

Currently the prompt routes billing/payment questions to the Conversational sub-agent, but Conversational returns `idle` for out-of-scope questions, leaving the user with no response. Change the orchestrator to handle billing questions directly with a short message ("Billing and payment management is not yet available in this assistant.") rather than routing.

#### 2.A.12 — Conversational 30-min retention note [Low]

**Source:** Round-1 M6; Round-2 GAP-11; Round-3 R21

In the ConversationalSubAgentTool description, note that the Conversational sub-agent retains conversational context for 30 minutes of idle time before reset. This avoids the orchestrator misattributing retained context to a routing error.

#### 2.A.13 — Remove redundant COMMERCE RULE block [Low]

**Source:** Round-1 L4; Round-3 R22

The COMMERCE RULE block at line 68 duplicates RULE 1 with no added scope. Remove it. Apply only after 2.A.1 and 2.A.2 are in place to avoid temporary contradiction with the escape-clause flow.

---

### 2.B — `customer/chat_agent.rb` — 3 fixes

#### 2.B.1 — Confirmation bypass requires exact phrase [Medium]

**Source:** Round-1 M2; Round-3 NEW-CUST-02

Current wording: "if the instruction includes any phrase indicating this is a walk-in or automated creation." Change to require an exact-phrase match against a small whitelist:
> Skip user confirmation only when the instruction contains the exact phrase `[walk-in]` or `[automated]` (with brackets). Otherwise always confirm before creating.

The bracketed phrase form prevents fuzzy matching against user-provided text like "I'm new here, walk-in only".

#### 2.B.2 — TOON-vs-message date rule [Low]

**Source:** Round-1 M3; Round-2 CROSS-03; Round-3 R12

Replace generic "use ISO 8601 format" with the TOON-preservation pattern:
> Dates inside TOON data blocks must be preserved verbatim — do not reformat them. Dates in conversational prose (responses to the user) should use human-readable form (e.g., "April 26, 2026"). The TOON-preserved ISO format is for downstream parsing; the prose form is for the user.

#### 2.B.3 — CAPABILITIES update entry requires customer code [Low]

**Source:** Round-2 CROSS-05

Current: "update an existing record". Change to: "update an existing record (requires the customer code, e.g., `C-XYZ`, in the request)". This guides the planner to generate self-contained queries with codes inline rather than name-only queries that produce `need feedback` responses.

---

### 2.C — `provider/chat_agent.rb` — 3 fixes

#### 2.C.1 — Unsupported create/update fallback [Low]

**Source:** Round-1 L1; Round-3 R16

Provider is search-only. Currently the agent says "Search-only — creating or updating a Provider record is NOT supported." but provides no graceful response when the user asks. Add:
> When the user requests a create or update operation, return a short message: "Provider record creation/update is not supported in this assistant. Please contact an administrator." Do not call any tool.

#### 2.C.2 — TOON-vs-message date rule [Low]

**Source:** Round-1 M3; Round-2 CROSS-03; Round-3 R12

Same pattern as 2.B.2 — replace generic ISO 8601 rule with the TOON-preservation pattern.

#### 2.C.3 — "Do not ask for confirmation" preemptive note [Low]

**Source:** Round-2 CROSS-04; Round-3 R20

Defensive: when Provider write tools are eventually enabled (separate feature), the default should be no confirmation. Add to output formatting guidelines:
> Do not ask the user for confirmation before performing a Provider operation. If confirmation is needed, the orchestrator (Assistant::ChatAI) will request it before calling this sub-agent.

---

### 2.D — `calendar/chat_agent.rb` — 2 fixes

#### 2.D.1 — Use available_providers roster as failsafe [Medium]

**Source:** Round-1 M1

The orchestrator already injects `available_providers_today` via transient_instructions. Calendar should use this roster as a failsafe when the in-session/waiting lists need a provider name resolved (for display purposes) and the prompt doesn't already have it.

Add to the agent's instructions: "When you need to display a provider's name and the in-session/waiting list TOON does not include it, look up the code in the `available_providers_today` roster injected at the top of this conversation."

#### 2.D.2 — Queue-overview labeled sections [Low]

**Source:** Round-2 GAP-15; Round-3 R17

When reporting queue state to the user (queue-overview path), structure the response with explicit labeled sections:
```
Waiting:
  - [list]
In Session:
  - [list]
```
This is consumed by the frontend rendering layer and benefits from a stable structure.

---

### 2.E — `commerce/chat_agent.rb` — 1 fix

#### 2.E.1 — Reconcile "relay verbatim" with structured schema [Medium]

**Source:** Round-3 NEW-COM-02

The prompt says "the tool returns a string. That string is your response. Copy it into your message…" but Commerce tools return JSON blobs `{status:, message:, data:}`. The schema response forces extraction of the `message` field, contradicting the verbatim instruction. Change to:
> Each Commerce tool returns a JSON object with a `message` field. Extract the `message` field and use it as your response to the user. Do not output the raw JSON.

---

### 2.F — `assistant/conversational_agent.rb` — 1 fix

#### 2.F.1 — Explicit standalone idle instruction [High]

**Source:** Round-2 CROSS-01

Currently the idle instruction is embedded inside a bullet at line 94. Promote it to a standalone, explicit statement:
> If the user's request is outside the scope of this agent (no Summary or Status tool applies), set `status: 'idle'` and return immediately without calling any tool.

This is the conversational counterpart to 1.7 — together they eliminate the Mistral-small infinite-loop failure mode.

---

### 2.G — `unfullfilled` → `unfulfilled` in prompt strings [High]

**Source:** Round-2 CROSS-02 (prompt side); Round-3 R11 (prompt side)

All prompt strings (heredocs and inline strings) that contain `"unfullfilled"` must be renamed to `"unfulfilled"`. This is part of the same atomic rename as 1.9 — one commit covers both. The pre-merge grep verification in Layer 1 catches both Ruby code and prompt string occurrences.

---

## Layer 3 — Planner / Capabilities

### 3.A — `assistant/planner_tool.rb`

#### 3.A.1 — Tool description threshold alignment [High]

**Source:** Round-2 GAP-01; Round-3 R6

Current description: "Use this tool when the user request requires 3 or more independent sub-agent operations…"
`Assistant::ChatAI` RULE 0 says "2 or more cross-domain operations".

The model sees the tool description when deciding to call PlannerTool; it sees RULE 0 when reasoning about routing. A 2-step cross-domain request matches RULE 0 but not the tool description, causing the planner to be bypassed.

**Fix:** Change PlannerTool description to "Use this tool when the user request requires 2 or more cross-domain operations…" — exactly aligned with RULE 0.

---

### 3.B — All five SubAgentTool files (`customer/`, `provider/`, `calendar/`, `commerce/`, `conversational/`)

#### 3.B.1 — Mark `query_state` as required [Medium]

**Source:** Round-2 GAP-07

A nil `query_state` silently bypasses `reset_sub_agent!`, carrying stale context into a new workflow. Add `required: true` to the `query_state` param declaration on all five SubAgentTools.

#### 3.B.2 — Remove dead `"instruction"` value from query_state description [Medium]

**Source:** Round-2 GAP-09

All five descriptions list three values: `"initialise, instruction, reply"`. Only `"initialise"` and `"reply"` have code paths. `"instruction"` is dead and confuses readers. Combined with 3.B.1, change to:

```ruby
param :query_state,
  desc: "query state: use 'initialise' to start a new sub-agent session " \
        "(clears prior context); use 'reply' for all subsequent turns " \
        "forwarding messages to the same sub-agent.",
  required: true
```

Apply across all five SubAgentTool files in a single edit.

#### 3.B.3 — Comment terminal vs. non-terminal pattern on Customer and Provider SubAgentTools [Low]

**Source:** Round-2 GAP-10

Calendar, Commerce, and Conversational SubAgentTools use `handle_terminal_halt`. Customer and Provider SubAgentTools intentionally return plain strings (non-terminal) so the orchestrator can chain them. This distinction is critical to the inject-then-halt pattern and is undocumented.

Add a Ruby comment block to `Customer::SubAgentTool` and `Provider::SubAgentTool`:

```ruby
# Returns a plain string (no terminal halt) so the orchestrator can
# chain a subsequent sub-agent call after this one. Terminal halt
# pattern (used by Calendar/Commerce/Conversational) is intentionally
# not applied here. Do NOT add `handle_terminal_halt` without
# revisiting the orchestrator's routing rules.
```

---

### 3.C — `assistant/plan_builder.rb`

#### 3.C.1 — Enriched planning prompt [Medium]

**Source:** Round-2 GAP-02 + GAP-03 + GAP-12; Round-3 R14

Add three blocks to the PlanBuilder LLM prompt:

1. **Code format conventions** — list the prefixes used in the system: `P-` for Provider, `C-` for Customer, `Q-` for Queue. The planner must use the correct prefix when generating queries.
2. **Self-contained query requirement** — each plan step's `query` field must include all codes/IDs needed for that step. Do not rely on prior-step output substitution (the executor does not perform substitution).
3. **Commerce terminality rationale** — Commerce steps are always terminal because Commerce tools halt with structured JSON the orchestrator returns directly to the user; there is no follow-up step after a Commerce call.

#### 3.C.2 — `validate!` rejects out-of-scope intents [Medium]

**Source:** Round-3 NEW-PLAN-03

The current `validate!` (lines 76–89) checks domain names and commerce terminality. It does not check whether the requested `intent` is within the domain's capabilities. The planner LLM can generate `{domain: "provider", intent: "create provider for Dr. Cruz"}` — Provider is search-only — and the plan executes, returns `unfulfilled`, gets marked completed (today) or paused (after 1.10), and the workflow fails downstream.

**Fix:** Extend `validate!` with a per-domain capability check. Define a constant mapping domain → allowed intent verbs (e.g., `:provider => [:search, :find]`, `:customer => [:search, :find, :create, :update]`). When validation finds an intent verb not in the domain's allowed set, raise a clear validation error rejecting the plan.

The intent verb extraction can be a simple regex match on the `intent` string for the relevant verbs. Exact mapping should be informed by the agent prompts' CAPABILITIES sections (and ideally extracted to a single shared source — see cross-cutting note below).

**Spec:** New or extended `spec/ai_agents/assistant/plan_builder_spec.rb` covering: valid plan passes; plan with out-of-scope intent (e.g., provider create) raises validation error.

---

### Cross-cutting Layer 3 note

3.C.2 needs the same per-domain capability list that 2.B.3, 2.C.1, and 2.E.1 reference. Consider extracting a single shared source — likely a constant in PlanBuilder or per-agent class — so the planner validation and the agent prompts cite the same truth. The current spec does not mandate this extraction (would expand scope), but a future cleanup may want to.

---

## Testing & Verification

### Spec Coverage Matrix

| Fix | Spec File | Assertion |
|-----|-----------|-----------|
| 1.1 | `spec/ai_agents/commerce/chat_agent/tools_spec.rb` | Tools array includes `VoidOrder` |
| 1.2 | `spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb` | Success response includes `data.toon` containing event queue ID |
| 1.3 | `spec/ai_agents/calendar/chat_agent/tools/start_session_spec.rb` | Success data includes updated waiting list |
| 1.4 | `spec/ai_agents/calendar/chat_agent/tools/finish_session_spec.rb` | Success data includes both lists |
| 1.5 | `spec/ai_agents/calendar/chat_agent/tools/in_session_list_spec.rb` | RecordNotFound returns failure string, not NameError |
| 1.6 | `spec/ai_agents/calendar/chat_agent/tools/waiting_list_spec.rb` | Error message uses customer_code value |
| 1.7 | `spec/ai_agents/assistant/base_tool_spec.rb` | Halts on `done`, `unfulfilled`, `idle`; not on others |
| 1.8 | `spec/ai_agents/customer/chat_agent/tools/create_spec.rb`, `update_spec.rb` | Validation failure asserts `status: "unfulfilled"` |
| 1.9 | All specs asserting on `"unfullfilled"` literal | Updated to `"unfulfilled"` in same diff |
| 1.10 | `spec/ai_agents/assistant/plan_executor_spec.rb` | Three branches: done → advance; unfulfilled → fail+pause; other → pause |
| 1.11 | `spec/ai_agents/provider/chat_agent/tools/find_spec.rb` | Continues passing with renamed constant |
| 1.12 | `spec/ai_agents/assistant/intent_router_spec.rb` | `#Q...` matches; `#R...` does not (no false positive) |
| 3.C.2 | `spec/ai_agents/assistant/plan_builder_spec.rb` | `validate!` rejects out-of-scope intents |

Layer 2 prompt changes have no direct unit-spec coverage (model behavior is what changes); see VCR re-record list below.

### VCR Cassettes to Re-record

The `unfullfilled` rename invalidates cassettes whose request bodies serialize tool schemas containing the misspelled string. Prompt changes in Layer 2 alter LLM responses, requiring re-record of behavior-affirming cassettes.

**Re-record command:**
```sh
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=mistral spec/ai_agents/<path>
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=deepseek spec/ai_agents/<path>
```

**Cassettes by flow:**

| Flow | Spec path |
|------|-----------|
| Calendar walk-in (Queue → StartSession path) | `spec/ai_agents/calendar/chat_agent_spec.rb` walk-in examples |
| Calendar queue overview / lists | `spec/ai_agents/calendar/chat_agent_spec.rb` overview examples |
| Customer create with confirmation | `spec/ai_agents/customer/chat_agent_spec.rb` create examples |
| Customer create planned via orchestrator | `spec/ai_agents/assistant/chat_ai_spec.rb` cross-domain examples |
| Conversational idle / out-of-scope | `spec/ai_agents/assistant/conversational_agent_spec.rb` |
| Commerce add line item / void / checkout | `spec/ai_agents/commerce/chat_agent_spec.rb` |
| Operation/Plan-driven flows | `spec/ai_agents/assistant/plan_builder_spec.rb`, `plan_executor_spec.rb` |
| Orchestrator routing rule examples | `spec/ai_agents/assistant/chat_ai_spec.rb` |

The implementer should run the full LLM test suite first to identify which cassettes break on schema mismatch, then targeted re-record per affected file.

### Mechanical Verification (pre-merge)

```sh
# Spelling rename atomicity
grep -rn 'unfullfilled' app/ spec/   # must return 0 hits
grep -rn ':unfullfilled\b' app/ spec/   # must return 0 hits

# Constant move atomicity
grep -rn 'RESULT_LIMIT' app/ spec/   # only PROVIDER_FIND_LIMIT references should remain
grep -rn 'profile_code' app/domains/calendar/ai_agents/   # 0 hits

# Layer 1 NameError gone
with-rvm bundle exec rspec spec/ai_agents/calendar/chat_agent/tools/in_session_list_spec.rb

# Full suite + lint
with-rvm bundle exec rspec
with-rvm bundle exec rubocop
```

### Smoke Test Plan (post-merge, manual)

Spin up `bin/dev` and exercise:

1. **Walk-in flow**: "queue new customer Maria with Dr. Reyes" — must complete Queue + StartSession sequence (validates 1.2, 1.3, 2.A.4, 2.A.10)
2. **Confirm-then-cancel**: "register patient John Doe" → "actually never mind, show me the waiting list" — must escape feedback loop (validates 2.A.2)
3. **Out-of-scope**: "what's the weather today" — must return idle response without infinite loop (validates 1.7, 2.F.1)
4. **Commerce void**: "void the last order" — must call VoidOrder tool (validates 1.1)
5. **Failed customer create planned**: queue someone with intentionally-invalid name → plan must pause, not advance (validates 1.8 + 1.10)

---

## Rollout

**Cadence:** Single atomic commit. All Layer 1 + Layer 2 + Layer 3 changes ship together.

**Pre-commit checklist (implementer runs before staging):**

1. All RSpec specs from the spec coverage matrix green: `with-rvm bundle exec rspec`
2. RuboCop clean: `with-rvm bundle exec rubocop`
3. Mechanical greps return zero hits
4. Affected VCR cassettes re-recorded
5. Smoke test plan executed locally; all five flows pass

**Branch:** `catalyst-ui-kit` (current).

**Staging:** Files staged only. The user commits manually after reviewing the diff (per CLAUDE.local.md).

**Commit message convention** (per project gitmoji style):
```
🔧 AI agent prompt + tool fixes — round 3 consolidated

Supersedes 2026-04-25 round-1 and round-2 specs (neither shipped).
Applies all unimplemented prior fixes plus 24 new audit findings.
```

**Post-merge monitoring (48 hours):**
- Mistral-small infinite loop signals (high token cost per session) — should drop to zero
- Plan step `:failed` rate (new branch from 1.10) — establish baseline
- Walk-in step 2 success rate (1.2 toon data fix) — should rise to ~100% on intended flows

---

## Out of Scope (explicit deferrals)

| Item | Why deferred |
|------|--------------|
| GAP-14 — Plan synthesis framing | Deterministic Ruby UX concern, not a prompt gap. Already deferred by round-2; round-3 maintains. |
| CROSS-D — PlanExecutor tenant context in background jobs | Runtime reliability concern; needs investigation of GoodJob tenant-switching guarantees, not a single-line fix. Tracked separately. |
| NEW-PROV-01 — Commented-out Provider Create/Update tools | Latent trap, not a current bug. Will be addressed when Provider write operations are intentionally enabled (separate feature spec). |
| NEW-CONV-02 — Personality month-index integrity | Code review item. Verify `AGENT_PERSONALITIES` hash completeness in a separate code-review pass. |
| NEW-CONV-01 — Conversational tool description enrichment | Already low-risk because the prompt provides explicit trigger keywords. Revisit if user reports wrong-tool routing. |
| Shared per-domain capability source (cross-cutting Layer 3 note) | Out of scope to keep this spec focused; future cleanup. |

---

## Risk Register

| Risk | Likelihood | Mitigation |
|------|------------|-----------|
| `unfullfilled` rename misses a file → halt-check fails at runtime | Low | Pre-merge grep verification covers `app/` and `spec/` |
| VCR cassette re-recording introduces drift in unrelated flows | Medium | Re-record targeted specs first; full re-record only if isolated re-records fail |
| Single-commit review fatigue → reviewer misses regression | Medium | Detailed commit message + this spec doc as a diff checklist |
| PlanExecutor structural change breaks plans in flight at deploy | Low | New branch fires only on `unfulfilled`/`need feedback`; existing `done` path unchanged |
| `PROVIDER_FIND_LIMIT` collides with future shared limit need | Low | If a shared limit becomes needed, lift to `BaseTool` then; YAGNI for now |
| 2.B.1 bracketed phrase form `[walk-in]` is too restrictive — internal flows that previously bypassed confirmation may now require it | Medium | Audit existing internal callers; if any rely on the prior fuzzy match, update them to use the explicit bracketed phrase |

---

## Supersedes

This spec supersedes:

- `docs/superpowers/specs/2026-04-25-ai-prompt-audit-fixes-design.md` (round-1, never shipped)
- `docs/superpowers/specs/2026-04-25-prompt-audit-fixes-round-2-design.md` (round-2, never shipped)

The two prior spec files remain on disk as historical reference but should not be implemented independently. Future audits should treat round-3 as the baseline.
