# AI Agent Prompt & Tool Fixes — Design Spec

**Date:** 2026-04-20
**Branch:** `catalyst-ui-kit`
**Scope:** P1 (critical), P2 (important), P3 (polish) — all tiers

---

## Background

A prompt engineering audit of the five AI agent files identified 23 gaps across correctness, clarity, constraint enforcement, and failure handling. This spec covers all fixes agreed upon in the design session. Changes fall into two layers: Ruby tool code (bugs) and prompt instruction text (5 agent files).

---

## Layer 1 — Ruby Tool Fixes

### 1.1 Commerce tools: success paths return wrong status (P1-A)

**Problem:** All four Commerce tools call `halt()` with `status: :unfullfilled` on their success paths. The orchestrator copies this status verbatim, so every successful Commerce operation surfaces as "unfullfilled" to the user.

**Fix:** Change `status: :unfullfilled` → `status: :done` on the success `halt()` call in:

| File | Success path location |
|------|-----------------------|
| `commerce/chat_agent/tools/add_line_item.rb` | `halt()` after `order.save!` |
| `commerce/chat_agent/tools/void_line_item.rb` | `halt()` after `order.save!` |
| `commerce/chat_agent/tools/finalize_checkout.rb` | `halt()` after `order.reload` |
| `commerce/chat_agent/tools/void_order.rb` | `halt()` after `order.update!` |

Failure-path `halt()` calls (RecordNotFound, not in checking_out status, etc.) remain `:unfullfilled` — those are correct.

`handle_terminal_halt` in `BaseTool` already checks for both `"done"` and `"unfullfilled"` — the fix doesn't break halt/broadcast behavior, only corrects what propagates to the orchestrator.

**Regression specs:** Add four specs — one per tool — asserting the success `halt()` payload contains `status: "done"`. Failure paths assert `status: "unfullfilled"`.

### 1.2 Provider::Find tool: no-criteria default (new behavior)

**Problem:** When no search parameters are given, `Provider::Find` currently returns all provider profiles with no filtering. The intended behavior is to list providers available today (scheduled to work today).

**Fix:** In `Provider::Find#execute`, when all parameters are nil, filter by:

```ruby
profiles = profiles.joins(:working_hours)
                   .merge(Calendar::WorkingHour.available_on(datetime: Time.zone.now))
```

`Calendar::WorkingHour.available_on(datetime:)` already exists and filters by weekday — no new model methods needed.

---

## Layer 2 — Prompt Instruction Changes

### 2.1 Commerce ChatAgent (`commerce/chat_agent.rb`)

**2.1a Expand finalize trigger vocabulary (P3-D)**
Add natural synonyms to the finalize trigger definition alongside the existing "finalize", "complete checkout", "confirm order":
- "finish the order", "close the order", "submit the order", "process payment", "done adding items"

**2.1b Void reason PII guardrail (P3-F)**
In the voiding procedure, when asking for a cancellation reason, add:
> "Ask for an operational reason (e.g., 'duplicate order', 'customer no-show') rather than clinical or personal details."

### 2.2 ChatAI orchestrator (`assistant/chat_ai.rb`)

**2.2a Reorder: persona before rules (P2-G)**
Move "You are a workflow orchestrator…" paragraph to the top of the prompt, before RULE 0 and RULE 0b. Rules constrain a known identity — the model should know what it is before reading constraints.

**2.2b Fix RULE 0 domain-count contradiction (P2-B)**
Change threshold from "3 or more independent sub-agent operations across different domains" to "2 or more cross-domain operations that require sequential execution." The existing examples already show 2-domain cases going to the planner; the rule text must match.

**2.2c "cancel" keyword disambiguation (P1-C)**
Add before RULE 0b:
> "RULE 0b applies only when the message contains no order receipt number. If the message contains 'cancel order ORD-...' or any order receipt number, route to the Commerce sub-agent — do NOT call retry_plan."

**2.2d Unhandled "unfullfilled" routing rule (P2-A)**
Add between routing rules 3 and 4:
> "If the last sub-agent returned status 'unfullfilled', stop and return that response to the user. Do NOT re-route to another sub-agent or retry."

**2.2e Walk-in workflow: Provider-name resolution parity (P2-C)**
In the walk-in start section, add the same Provider-name resolution path that exists in the regular start-session workflow:
> "If the user supplied a Provider NAME (not a code starting with 'P'), resolve it first: call the Provider sub-agent to look up the code, then include that code in the Calendar 'Queue and immediately start' instruction."

**2.2f Document query_state values (P3-A)**
In the "How to call sub-agents" section, add:
> "Use `query_state: 'initialise'` to start a new sub-agent session (clears prior state). Use `query_state: 'reply'` for all subsequent turns forwarding messages to the same sub-agent."

**2.2g Idle loop guard for Conversational sub-agent (P3-E)**
Add to routing rules:
> "If the Conversational sub-agent returns status 'idle', do NOT re-route to it. Return the response to the user and wait for a new message."

### 2.3 Calendar ChatAgent (`calendar/chat_agent.rb`)

**2.3a Re-queue notification (P2-E)**
In the queuing procedure, add:
> "If the tool response indicates the customer was re-assigned to a different provider (rather than newly queued), include that context in your reply to the user."

**2.3b Sequential fallback for parallel tool calls (P3-B)**
In the overview/summary procedure, clarify:
> "Call both tools; if called sequentially, treat 'Failure: Empty list' from the first as 'no records' and proceed to call the second regardless."

**2.3c Provider-name failsafe ownership note (P3-G)**
Add a note alongside the Provider-name constraint:
> "Note: the orchestrator is expected to resolve Provider names to codes before calling this agent. This rule is a failsafe for unexpected direct calls."

**2.3d Queue tool failure specs (regression prevention)**
Specs asserting Queue tool failure paths (RecordNotFound, invalid queue) call `halt()` and return `status: "unfullfilled"`. This ensures no path exists where StartSession could be called after a failed Queue.

### 2.4 Customer ChatAgent (`customer/chat_agent.rb`)

**2.4a Replace stale date interpolation (P1-D)**
Remove `#{6.months.ago.to_date}` (evaluated once at class load, stale during long-running processes). Replace with:
> "the maximum lookback is 6 months before today's date; reject requests beyond this range"

**2.4b Document intentional "created today" default (P2-D/C)**
Make the no-criteria default explicit:
> "Note: when no search criteria is provided, this agent defaults to listing records created today. This is intentional."

**2.4c Robustify walk-in bypass trigger (P3-C)**
Replace the fragile substring match on specific phrases with a semantic trigger:
> "Skip confirmation if the instruction includes any phrase indicating this is a walk-in or automated creation (e.g., 'do not ask for confirmation', 'this is a walk-in', 'immediately')."

### 2.5 Provider ChatAgent (`provider/chat_agent.rb`)

**2.5a Update no-criteria default behavior (P2-D — behavior change)**
Replace "If no search criteria is provided, ask the user what they would like to search by" with:
> "If no search criteria is provided, list all providers available today (those scheduled to work today)."

**2.5b First + last name composition guidance (P2-F)**
In the creation procedure, step 1, add:
> "If the user provides a first name and last name separately, combine them into a single full name value before calling the create tool."

---

## Delivery

- **Branch:** `catalyst-ui-kit` (current branch)
- **Commits:** Two commits — Ruby fixes first, then prompt changes
- **Staging:** Files staged only, no commit (user commits manually)
- **Not in scope:** `WaitingList` `profile_code` NameError (G12) — deferred

---

## Files Changed

| File | Change type |
|------|-------------|
| `commerce/chat_agent/tools/add_line_item.rb` | Ruby fix |
| `commerce/chat_agent/tools/void_line_item.rb` | Ruby fix |
| `commerce/chat_agent/tools/finalize_checkout.rb` | Ruby fix |
| `commerce/chat_agent/tools/void_order.rb` | Ruby fix |
| `provider/chat_agent/tools/find.rb` | Ruby — new behavior |
| `commerce/chat_agent.rb` | Prompt |
| `assistant/chat_ai.rb` | Prompt |
| `calendar/chat_agent.rb` | Prompt |
| `customer/chat_agent.rb` | Prompt |
| `provider/chat_agent.rb` | Prompt |
| `spec/ai_agents/commerce/…` | New specs |
| `spec/ai_agents/calendar/…` | New specs |
