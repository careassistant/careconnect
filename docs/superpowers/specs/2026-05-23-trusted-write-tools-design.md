# Trusted Write Tools — Auto-Execute Without Confirmation

**Date:** 2026-05-23
**Status:** Approved

## Problem

All write tools currently require a two-turn confirmation cycle: DispatchAgent emits `"confirmation"`, user says "yes", ConfirmGate opens, ActorAgent fires. For low-risk, flow-continuation operations (queuing a customer, creating a customer, starting a session, adding an order item) this friction degrades staff UX — these are expected, recoverable actions that should execute immediately.

## Goal

Introduce a `trusted?` classification on write tools so a subset can execute in one user turn. The ActorAgent remains the sole executor of all tools. DispatchAgent still announces what it's about to do, then the Orchestrator immediately runs the ActorAgent — two assistant messages in one user turn.

## User Experience

```
Staff:     "Queue Maria"
Assistant: "Queuing Maria for Dr. Santos..."   ← announcement (DispatchAgent message)
Assistant: "Done — Maria is #3 in queue."      ← result (ActorAgent response)
```

```
Staff:     "Update Maria's name to Maria Santos"
Assistant: "Update Maria's full name to Maria Santos. Confirm? (yes/no)"  ← still gated
Staff:     "yes"
Assistant: "Done — name updated."
```

## Architecture

### 1. Tool classes — `trusted?` method

Four write tools get `def self.trusted? = true`:

| Tool | Reason |
|------|--------|
| `Tools::CreateCustomer` | New record, recoverable |
| `Tools::QueueCustomer` | Queue add, easily removed |
| `Tools::StartQueuedSession` | Expected next step in queue flow |
| `Tools::AddItemToOrder` | Expected during active session |

All other tools (`UpdateCustomer`, `FinishSession`) default to `trusted? = false`. The method lives on each class individually — no base class change needed.

### 2. ToolRegistry — `tool_catalogs` surface

The `tools` method gains a third type label: `"auto"` (trusted write). Sort order: `read` → `auto` → `write`.

```
  add_item_to_order              — auto  — ...
  create_customer                — auto  — ...
  queue_customer                 — auto  — ...
  start_queued_session           — auto  — ...
  finish_session                 — write — ...
  update_customer                — write — ...
```

This lets the DispatchAgent prompt teach the distinction from the catalog itself — no hard-coded tool names in the prompt text.

### 3. New dispatch status: `"auto"`

`ParsedDispatchResponse` accepts three statuses:

| Status | Meaning |
|--------|---------|
| `"done"` | ActorAgent runs, read tools only |
| `"auto"` | Announcement shown + ActorAgent runs immediately, trusted writes allowed |
| `"confirmation"` | Confirmation message shown, wait for user affirmative |
| `"pending"` | Clarification needed, wait for user input |

DispatchAgent emits `"auto"` with a brief present-tense announcement (`confirmation_message`) and the usual `tool_names` + `prompt` fields.

### 4. Orchestrator changes

**`route_dispatch`** — new `"auto"` case:

```ruby
when "auto"
  chat.add_message(role: :assistant, content: parsed.confirmation_message)
  run_actor(chat:, category:, gate:, prior_status:, parsed:, chat_dispatch:)
```

The announcement is added first, then the actor runs in the same pipeline turn — two `add_message` calls, one user turn.

**`compute_allowed_writes`** — trusted writes bypass the confirmation gate:

```ruby
# Before
return named_set.reject(&:write?) unless prior_status == "confirmation" && gate == :open

# After
return named_set.reject { |klass| klass.write? && !klass.trusted? } unless prior_status == "confirmation" && gate == :open
```

Result:
- `read` tools → always passed to ActorAgent
- `auto` (trusted write) tools → always passed to ActorAgent
- `write` (non-trusted) tools → only passed when `prior_status == "confirmation" && gate == :open`

### 5. DispatchAgent prompt changes

Add a section explaining the three action types using the catalog labels:

> **Tool types in the catalog:**
> - `read` — call via `done` freely; no confirmation needed.
> - `auto` — call via `auto`; include a brief present-tense action announcement (e.g. "Queuing Maria for Dr. Santos..."). Executes immediately without user confirmation.
> - `write` — call via `confirmation`; ask the user to confirm before proceeding.

### 6. ActorAgent prompt changes

Minor: note that `auto` tools are pre-approved by the time ActorAgent runs — no special handling needed. The actor returns a concise result message (not another announcement).

## Data Flow

```
User turn: "Queue Maria for Dr. Santos"
    ↓
DispatchAgent
  → {status: "auto",
     confirmation_message: "Queuing Maria for Dr. Santos...",
     tool_names: ["queue_customer"],
     prompt: "Queue customer Maria (C-XYZ) for provider Dr. Santos (P-ABC)."}
    ↓
Orchestrator#route_dispatch  ("auto" branch)
  1. chat.add_message("Queuing Maria for Dr. Santos...")   ← message 1 to user
  2. compute_allowed_writes → queue_customer passes (trusted? = true)
  3. ActorAgent.create_agent! + ask(prompt)
  4. chat.add_message(actor_resp.content)                  ← message 2 to user
```

## Error Handling

No change. If a trusted tool returns an error (e.g. customer not found), the ActorAgent surfaces it in the result message as normal. The announcement message is already in the chat at that point — acceptable since it reflects what was attempted.

## Files Changed

| File | Change |
|------|--------|
| `app/domains/assistant/services/assistant/tools/create_customer.rb` | Add `def self.trusted? = true` |
| `app/domains/assistant/services/assistant/tools/queue_customer.rb` | Add `def self.trusted? = true` |
| `app/domains/assistant/services/assistant/tools/start_queued_session.rb` | Add `def self.trusted? = true` |
| `app/domains/assistant/services/assistant/tools/add_item_to_order.rb` | Add `def self.trusted? = true` |
| `app/domains/assistant/services/assistant/tool_registry.rb` | `tools` method: `"auto"` type label + sort order |
| `app/domains/assistant/services/assistant/parsed_dispatch_response.rb` | Accept `"auto"` status |
| `app/domains/assistant/services/assistant/orchestrator.rb` | `route_dispatch` + `compute_allowed_writes` |
| `app/domains/assistant/services/assistant/dispatch_agent.rb` | Prompt: teach `auto` vs `write` dispatch |
| `app/domains/assistant/services/assistant/actor_agent.rb` | Prompt: minor note on `auto` tools |

## Testing

- **Unit — tool classes:** `trusted?` returns true for the 4 tools, false for all others.
- **Unit — `compute_allowed_writes`:** trusted writes pass through without gate open; non-trusted writes still blocked.
- **Unit — `ParsedDispatchResponse`:** `"auto"` status parses correctly.
- **e2e cassette:** one scenario where a trusted write (e.g. `queue_customer`) fires without a prior confirmation turn — two assistant messages appear.

## Out of Scope

- `finish_session` and `update_customer` remain gated — destructive enough to warrant confirmation.
- No UI changes needed; two consecutive assistant messages are already supported.
