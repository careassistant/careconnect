# Parent-chat confirmation state — design

**Date:** 2026-06-22
**Branch:** orchestrator-confirmation-refactor
**Status:** Approved (design)

## Problem

Confirmation / continuation state is split across **two child chats**, never the
parent:

| Lane  | Child agent     | `ai_session` fields                              | "Pending?" derived from                       |
|-------|-----------------|--------------------------------------------------|-----------------------------------------------|
| Write | `DispatchAgent` | `{"category" => "session_ops"}`                  | an **open** DispatchAgent child (`SessionStore.pending?`) |
| Read  | `DeskAgent`     | `{"pending_followup" => true, "last_category" => "analytics"}` | `pending_followup == true` on open DeskAgent child |

`Orchestrator#resolve_category` reaches into both child types to decide whether
to inherit a category or re-classify:

```ruby
def resolve_category(message)
  if dispatch_open? && answered_confirmation?(message)      # affirmative? || option_pick?
    dispatch_category || CategoryClassifier.classify(message)
  elsif desk_pending? && ConfirmGate.affirmative?(message)
    desk_last_category
  else
    CategoryClassifier.classify(message)
  end
end
```

Problems:

- State lives in two places (`DispatchAgent` child vs `DeskAgent` child) with
  duplicated lookup helpers (`dispatch_open?`, `dispatch_category`,
  `desk_pending?`, `desk_last_category`).
- The "is this a confirmation of the prior turn vs a new goal" judgment is
  duplicated per lane and reads from child chats.
- The write-gate prior-status comes from `previous_dispatch_status`, which
  re-parses the dispatch child's last assistant message (`content_raw`) — fragile.

## Goals

1. Move confirmation / continuation state onto the **parent** chat's
   `ai_session` — one place, not two child types.
2. In `resolve_category`, **first** decide whether the message is a confirmation
   of the prior turn; if so, reuse the stored category instead of re-classifying.
3. Strengthen / consolidate the "confirmation vs new task" determination.

## Decisions

- **Parent `ai_session` is the sole source of truth** for "is there a pending
  action awaiting the user." `SessionStore.pending?` reads the parent. Child
  chats become pure LLM scratchpads with no `ai_session` writes.
- **Detection is deterministic** — reuse existing `ConfirmGate` primitives
  (anchored affirmative/negative regex, `option_pick?` exact-value + cosine).
  No new LLM call. A free-form new request falls through to the classifier.

## Design

### 1. State shape (parent `chat.ai_session`)

```ruby
chat.ai_session = {
  "category" => "session_ops",   # in-flight category (string)
  "awaiting" => "confirmation"   # "confirmation" | "pending" | "followup" | absent
}
```

Two keys only. **Options stay on the last assistant `Message`**
(`previous_message.options`) — `ConfirmGate.option_pick?` already reads them from
there, so they are not duplicated into `ai_session`.

`awaiting` doubles as the write-gate's prior-status: `"confirmation"` is the only
value that opens non-trusted writes. This **replaces `previous_dispatch_status`**
(the `content_raw` re-parse) with a single parent read captured at turn start.

### 2. `SessionStore` redefined (stable seam)

```ruby
module SessionStore
  module_function

  def pending?(chat)
    chat.ai_session.is_a?(Hash) && chat.ai_session["awaiting"].present?
  end

  def clear(chat)
    chat.update!(ai_session: {})
  end
end
```

`ConfirmGate.pending_signal?` collapses to delegate to `SessionStore.pending?`
(the legacy `pending_action` branch is removed — already dead in v3). Public
predicate `SessionStore.pending?(chat)` is unchanged, so the bulk of flow specs
remain valid: they assert pending true/false at flow points, which still holds
as long as `awaiting` is set/cleared at equivalent moments.

### 3. `resolve_category` — confirmation-first

```ruby
DESK_CATEGORIES = %i[meta lookup analytics].freeze

def resolve_category(message)
  if awaiting? && continuation?(message) && session_category
    session_category                       # reuse stored category, skip classifier
  else
    CategoryClassifier.classify(message)   # new goal
  end
end

def awaiting?
  chat.ai_session.is_a?(Hash) && chat.ai_session["awaiting"].present?
end

def session_category
  raw = chat.ai_session["category"]
  raw.to_sym if raw.present?
end

def continuation?(message)
  ConfirmGate.affirmative?(message) || ConfirmGate.option_pick?(message, previous_message)
end

def desk_category?(category)
  DESK_CATEGORIES.include?(category)
end
```

This unifies the two current branches into one. Lane is derived from the
category as today: `desk_category?` → `run_desk`, otherwise dispatch.

### 4. Setting / clearing `awaiting`

| Turn outcome                                    | parent `ai_session`               |
|-------------------------------------------------|-----------------------------------|
| Dispatch `confirmation` / `pending`             | `{category, awaiting: status}`    |
| Dispatch `auto` / `done` → actor runs           | cleared (`SessionStore.clear`)    |
| Dispatch `unfulfilled`                          | cleared                           |
| Desk turn ends in a question / `confirmation`   | `{category, awaiting: "followup"}`|
| Desk turn resolved (no follow-up)               | cleared                           |
| Parse failure                                   | left as-is (retry-able, as today) |

Category is persisted on the parent when a dispatch/desk flow is entered;
`awaiting` is set from the response.

### 5. Negative / cancel

The top-of-`call` short-circuit generalizes from `dispatch_open?` to the
**dispatch-lane awaiting** check, preserving today's behavior that a bare "no"
cancels a write flow but a desk follow-up "no" does not:

```ruby
if ConfirmGate.negative?(message) && dispatch_awaiting?
  SessionStore.clear(chat)
  close_open_children!
  force_abort!
  return chat.add_message(role: :assistant, content: {status: :abort, message: NEGATIVE_REPLY}.to_json)
end

def dispatch_awaiting?
  awaiting? && !desk_category?(session_category)
end
```

### 6. Write gate

`prior_status` is sourced from the parent `awaiting` captured at the start of the
turn (before any mutation), not from re-parsing the dispatch child:

```ruby
prior_awaiting = chat.ai_session["awaiting"]   # captured before this turn's update
# ...
gate_open = prior_awaiting == "confirmation" && gate == :open
```

`previous_dispatch_status` is removed.

## Files touched

- `app/domains/assistant/services/orchestrator.rb` — `resolve_category`,
  negative short-circuit, set/clear `awaiting` in `route_dispatch` / `run_actor`
  / `run_desk`, remove `dispatch_open?`/`dispatch_category`/`desk_pending?`/
  `desk_last_category`/`previous_dispatch_status`/`pending_dispatch_agent`
  child-`ai_session` writes, add `awaiting?`/`session_category`/`continuation?`/
  `desk_category?`/`dispatch_awaiting?`.
- `app/domains/assistant/services/session_store.rb` — redefine `pending?`, add
  `clear`, drop legacy no-ops.
- `app/domains/assistant/services/confirm_gate.rb` — `pending_signal?` delegates
  to `SessionStore.pending?`; drop legacy `pending_action` branch.
- `app/domains/assistant/ARCHITECTURE.md` — update the "Pending state" section.

The `DispatchAgent` open-child lookup is still needed to route a continuation
into the same dispatch scratchpad, but its open-ness is no longer the pending
signal.

## Testing

- Rewrite `spec/domains/assistant/session_store_spec.rb` to set/assert parent
  `ai_session["awaiting"]` instead of an open dispatch child.
- Rewrite the desk-pending assertions in `spec/domains/assistant/orchestrator_spec.rb`
  (~3 examples around lines 50–74) to assert parent `ai_session`.
- `spec/domains/assistant/orchestrator_flows_spec.rb` stays green via the
  preserved `SessionStore.pending?` contract (verify after each step).
- `spec/domains/assistant/confirm_gate_spec.rb` — update `pending_signal?` setup
  to parent `ai_session["awaiting"]`.
- New unit specs:
  - `resolve_category` reuses stored category on affirmative / option-pick when
    awaiting; classifies a new goal otherwise.
  - Write gate: prior-status sourced from `awaiting`; non-trusted write opens
    only when `awaiting == "confirmation"` AND gate `:open`.
  - Negative cancels the dispatch lane only (desk follow-up "no" does not cancel).

## Known limitation (preserved, not fixed here)

A brand-new goal of a *different* category while a dispatch child is still open
reuses that open child (today's behavior). Out of scope for this refactor —
documented so it is not mistaken for a regression.
