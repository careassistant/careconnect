# Walk-in Availability Rule Design

**Date:** 2026-05-21
**Branch:** `care-connect-v3-agent`
**Builds on:** v3 architecture (see `docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`)
**Status:** Design

---

## Summary

Walk-in sessions are only allowed when a provider can immediately serve the
customer. When the requested provider is in another session — or no provider
was named and none are free — the assistant proposes the customer be queued
instead. Staff is presented with numbered options and picks one (`1`, `2`,
`3`); the assistant executes the picked action after the gate unlocks on the
digit.

The change is small: extend `ConfirmGate` to accept digit picks, extend
`QueueCustomer` with an optional `provider_id`, add `ListAvailableProviders`
as a new read tool, and update `BASE_PROMPT` to teach the LLM the
walk-in branching logic. No new domain model.

---

## Motivation

v3's `StartWalkInSession` tool already returns `{error: "provider_busy"}` when
the requested provider is in session. Today the LLM sees that error and ad-hoc
recovers — sometimes coherently, sometimes not. The product rule is firmer:
walk-ins are only ever STARTED when a provider can begin immediately;
otherwise the customer goes to a queue. Hard-code that behavior so staff
always gets a consistent fallback flow with an explicit option pick instead of
hoping the LLM phrases the choice well on its own.

The staff-facing UX is two-turn in both branches:

| First turn | Assistant proposes | Staff replies | Result |
|---|---|---|---|
| `walk-in John with Alice for haircut` (Alice free) | "Start walk-in: John + Alice + haircut. Confirm? (yes/no)" | `yes` | `start_walk_in_session` fires |
| `walk-in John with Alice for haircut` (Alice busy) | "Alice is in session until ~14:45. (1) Queue John for Alice (2) Queue John (any provider) (3) Cancel" | `1` | `queue_customer(provider_id: Alice.id)` fires |
| `walk-in John for haircut` (no provider, Maria free) | "Start walk-in: John + Maria (first available) + haircut. Confirm? (yes/no)" | `yes` | `start_walk_in_session` fires |
| `walk-in John for haircut` (no provider, all busy) | "All providers in session. (1) Queue John (any provider) (2) Cancel" | `1` | `queue_customer` fires |

---

## Architecture

```
ChatAskJob (GoodJob)
     │
     ▼
Assistant::Orchestrator (unchanged turn driver)
     │
     ├─ Category :session_ops, gate :closed
     │       │
     │       ▼
     │  OrchestratorAgent → DeepSeek tool-use loop
     │       │
     │       ├─ tool: find_customer (always)
     │       ├─ tool: find_provider (when provider named) OR
     │       │        list_available_providers (when no provider)
     │       │
     │       ├─ Provider available?
     │       │     YES → propose start_walk_in_session (sets pending)
     │       │     NO  → present numbered options (sets pending,
     │       │           CONFIRM_REQUEST matches "(1) ... (2) ...")
     │
     ├─ Turn 2: user replies "yes" or "1"
     │       │
     │       ▼
     │  ConfirmGate.evaluate → :open
     │  (AFFIRMATIVE matches "yes", OPTION_PICK matches "1")
     │       │
     │       ▼
     │  OrchestratorAgent → DeepSeek with write tools loaded
     │       │
     │       ├─ "yes" branch  → start_walk_in_session
     │       └─ digit branch  → queue_customer with/without provider_id
```

Decision tree lives in `BASE_PROMPT`, not in code. The confirm gate enforces
the safety boundary (no write without staff confirmation). The LLM is free to
pick the wrong branch (e.g. propose queue when start would have worked), but
staff still has to explicitly confirm before any write fires.

---

## Components

### 1. `Assistant::ConfirmGate` — digit-pick support

Add two regex constants and extend `evaluate` + `confirmation_request?`:

```ruby
module Assistant
  module ConfirmGate
    AFFIRMATIVE     = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i.freeze
    NEGATIVE        = /\A\s*(no|n|cancel|stop|wait|don't|huwag|hindi)\s*[.!]?\s*\z/i.freeze
    OPTION_PICK     = /\A\s*\(?([1-9])\)?\s*[.!]?\s*\z/.freeze            # NEW
    CONFIRM_REQUEST = /\b(confirm\??|yes\/no|y\/n|proceed\??|shall i|should i)\b/i.freeze
    OPTION_REQUEST  = /^\s*\(\d+\)\s+\S/.freeze                            # NEW

    def self.option_pick?(message)    = OPTION_PICK.match?(message.to_s)
    def self.option_pick(message)
      m = OPTION_PICK.match(message.to_s)
      m && m[1].to_i
    end

    def self.confirmation_request?(text)
      CONFIRM_REQUEST.match?(text.to_s) || OPTION_REQUEST.match?(text.to_s)
    end

    def self.evaluate(chat, user_message)
      return :closed unless chat.ai_session.is_a?(Hash) && chat.ai_session["pending_action"].present?
      return :open if affirmative?(user_message) || option_pick?(user_message)

      :closed
    end
  end
end
```

Behaviour:

- `"1"`, `"2"`, `"(3)"`, `"1."` → digit pick (range 1–9).
- `"1 queue alice"`, `"0"`, `"12"`, `"10"` → not a digit pick (anchored regex,
  single digit only).
- Solitary digit with no `pending_action` → gate stays `:closed` (the LLM
  never invited a pick, so the digit is meaningless).
- The LLM's prior message containing `(1) ... (2) ... (3) ...` triggers
  `confirmation_request?` → `Orchestrator#update_pending` stores
  `pending_action` so the next-turn digit pick opens the gate.

### 2. `Assistant::Tools::QueueCustomer` — optional `provider_id`

```ruby
class Assistant::Tools::QueueCustomer < RubyLLM::Tool
  description "Add a customer to the waiting queue. " \
              "If provider_id is given, queue under that provider's line; " \
              "otherwise queue in the generic line."

  param :customer_id,   type: :integer, required: true
  param :provider_id,   type: :integer, required: false,
                        desc: "If provided, customer joins this provider's queue. " \
                              "Omit for a generic queue entry."
  param :service_codes, type: :array,   required: false, ...

  def execute(customer_id:, provider_id: nil, service_codes: nil)
    customer = Customer::Record.find_by(id: customer_id)
    return { error: "not_found" } unless customer

    owner = provider_id ? Provider::Profile.find_by(id: provider_id) : Organization.current
    return { error: "provider_not_found" } if provider_id && owner.nil?

    if (existing = existing_queued_event_for(customer, owner))
      return { error: "already_queued",
               queue_position: position_of(existing) }
    end

    event = build_queue_event(customer: customer, owner: owner)
    event.queue_with_details(title: queue_title(customer, service_codes))
    event.save!(context: :queue)

    {
      customer_code: customer.code,
      provider_code: provider_id ? owner.code : nil,
      queue_position: position_of(event),
      summary: queue_summary(customer, owner, provider_id)
    }.compact
  end

  private

  def existing_queued_event_for(customer, owner)
    # Dedupe per-line: customer can be in Alice's line AND Bob's line
    # simultaneously, but not twice in Alice's line.
    Calendar::Event.status_upcoming
                   .where(customer: customer, owner: owner)
                   .order(:starts_at).first
  end

  # ... position_of, queue_title, queue_summary helpers ...
end
```

`Calendar::Event.verify_customer_uniqueness` (per Task 14) is today-scoped and
fires across all non-`:occured` statuses. So queueing the same customer for
both Alice and Bob in one day will fail at the AR layer. We accept that as
the floor — the tool's own dedup is by `(customer, owner)` for clarity, but
the AR layer remains authoritative.

### 3. `Assistant::Tools::ListAvailableProviders` (new)

Read tool. Returns up to 5 providers who are NOT currently in session.

```ruby
class Assistant::Tools::ListAvailableProviders < RubyLLM::Tool
  description "List providers who are currently available (not in a session). " \
              "Returns up to 5. Use when no provider is named in a walk-in request."

  def self.read?  = true
  def self.write? = false

  def execute
    busy_ids = Calendar::Event.status_in_session
                              .where(owner_type: "Provider::Profile")
                              .pluck(:owner_id)
    records  = Provider::Profile.where.not(id: busy_ids).order(:id).limit(5)
    return { error: "no_providers_available" } if records.empty?

    { providers: records.map { |p| { id: p.id, code: p.code, full_name: p.full_name } } }
  end
end
```

"Available" means `provider.bookings.status_in_session.none?` (the same
definition `find_provider` already uses). Future schedule-aware definitions
(on-shift, future bookings within N minutes) are out of scope.

### 4. `Assistant::ToolRegistry` — register the new tool

```ruby
CATEGORY_TOOLS = {
  customer_ops: %i[find_customer create_customer update_customer],
  session_ops:  %i[find_customer find_provider find_service list_queue
                   list_available_providers
                   queue_customer start_walk_in_session finish_session],
  multi:        %i[find_customer create_customer update_customer
                   find_provider find_service list_queue list_available_providers
                   queue_customer start_walk_in_session finish_session],
  out_of_scope: []
}.freeze

TOOL_CLASSES = {
  ...,
  list_available_providers: Assistant::Tools::ListAvailableProviders,
}.freeze
```

Total tool count goes from 9 → 10. `:session_ops` and `:multi` get the new
read tool. `:customer_ops` is unaffected.

### 5. `Assistant::PromptBuilder::BASE_PROMPT` — walk-in guidance

Append after the existing `Rules:` block:

```
Walk-in flow:
- When staff requests a walk-in session, always check provider availability
  first using find_provider (or list_available_providers if no provider was
  named).
- If the chosen provider is NOT currently_busy: propose start_walk_in_session
  and ask "Confirm? (yes/no)".
- If the chosen provider IS currently_busy: do NOT call start_walk_in_session.
  Instead, present these numbered options and wait for the staff to pick:
    (1) Queue <customer> for <provider>
    (2) Queue <customer> (any provider)
    (3) Cancel
  When staff picks 1, call queue_customer with provider_id set.
  When staff picks 2, call queue_customer with no provider_id.
  When staff picks 3, reply "Cancelled." and do nothing.
- If no provider was named and any provider is available: pick the first one
  from list_available_providers, propose start_walk_in_session.
- If no provider was named and none are available: present
    (1) Queue <customer> (any provider)
    (2) Cancel
```

### 6. `Assistant::Orchestrator` — no change

`update_pending` already triggers `SessionStore.set_pending` when the LLM's
text matches `ConfirmGate.confirmation_request?`. Extending that regex (in §1)
to also match `(\d+)` enumerated lists means orchestration picks up the
numbered options automatically. The `evaluate` extension does the rest. No
new code in the orchestrator.

---

## Data flow

### Provider explicit + available

```
Turn 1 — staff: "walk-in John with Alice for haircut"
  Gate → :closed
  Classifier → :session_ops
  Tools (gate-filtered, reads only):
    find_customer, find_provider, find_service, list_queue,
    list_available_providers
  LLM:
    → find_customer(query: "John")    → { id: 42, code: C-X, full_name: "John Smith" }
    → find_provider(query: "Alice")   → { id: 7, currently_busy: false }
    → find_service(query: "haircut")  → { code: "HAIRCUT" }
    → "Start walk-in: John (C-X) + Alice (P-A) + haircut. Confirm? (yes/no)"
  Orchestrator → set_pending(summary: "...", category: "session_ops")

Turn 2 — staff: "yes"
  Gate → :open (AFFIRMATIVE matches)
  Tools (writes included):
    + queue_customer, start_walk_in_session, finish_session
  LLM:
    → start_walk_in_session(customer_id: 42, provider_id: 7, service_codes: ["HAIRCUT"])
  Tool returns: { event_id, event_code, order_code, summary }
  LLM: "Walk-in started — session S-DEF."
  Orchestrator → clear_pending
```

### Provider explicit + busy

```
Turn 1 — staff: "walk-in John with Alice for haircut"
  Gate → :closed
  Classifier → :session_ops
  LLM:
    → find_customer(query: "John")    → { id: 42, code: C-X }
    → find_provider(query: "Alice")   → { id: 7, currently_busy: true,
                                           next_free_at: "2026-05-21T14:45:00Z" }
    → "Alice is in session until ~14:45.
       (1) Queue John for Alice
       (2) Queue John (any provider)
       (3) Cancel"
  Orchestrator → set_pending (OPTION_REQUEST regex matches "(1) ...")

Turn 2 — staff: "1"
  Gate → :open (OPTION_PICK matches)
  Tools (writes included)
  LLM (sees prior message naming "(1) Queue John for Alice" + customer_id 42 + provider_id 7):
    → queue_customer(customer_id: 42, provider_id: 7)
  Tool returns: { customer_code, provider_code: "P-A", queue_position: 3, summary }
  LLM: "Queued John at position 3 for Alice."
  Orchestrator → clear_pending
```

### No provider + first available

```
Turn 1 — staff: "walk-in John for haircut"
  LLM:
    → find_customer(query: "John") → { id: 42 }
    → list_available_providers     → { providers: [{ id: 9, full_name: "Maria" }, ...] }
    → find_service(query: "haircut") → { code: "HAIRCUT" }
    → "Maria is available. Start walk-in: John + Maria + haircut. Confirm? (yes/no)"
Turn 2: same as 'provider explicit + available'.
```

### No provider + all busy

```
Turn 1:
  LLM:
    → find_customer → { id: 42 }
    → list_available_providers → { error: "no_providers_available" }
    → "All providers are in session.
       (1) Queue John (any provider)
       (2) Cancel"
Turn 2 — staff: "1":
  LLM → queue_customer(customer_id: 42)   # no provider_id
  LLM: "Queued John at position 5."
```

---

## Testing strategy

| Layer | Spec file | New / changed | LLM? |
|---|---|---|---|
| Gate digit-pick logic | `spec/domains/assistant/confirm_gate_spec.rb` | +8 examples | No |
| `QueueCustomer` provider scope | `spec/domains/assistant/tools/queue_customer_spec.rb` | +3 examples | No |
| `ListAvailableProviders` | `spec/domains/assistant/tools/list_available_providers_spec.rb` | NEW (5 examples) | No |
| `ToolRegistry` includes new tool | `spec/domains/assistant/tool_registry_spec.rb` | update 5 existing examples | No |
| `BASE_PROMPT` walk-in guidance | `spec/domains/assistant/prompt_builder_spec.rb` | +2 examples | No |
| Busy-provider orchestration | `spec/domains/assistant/orchestrator_spec.rb` | +1 context | Yes (both) |
| End-to-end busy-provider | `spec/features/assistant/v3_orchestrator_flows_spec.rb` | +1 example | Yes (both) |

New cassettes:
- `spec/cassettes/assistant/orchestrator/walk_in_busy_provider_pick_queue_for_provider.yml`
- `spec/cassettes/features/assistant/v3_walk_in_busy.yml`

---

## Open items for the implementation plan

1. **`Calendar::Event.verify_customer_uniqueness` interaction.** The model
   validates customer uniqueness across all non-`:occured` statuses today.
   Need a spec to confirm `queue_customer(customer_id, provider_id: Alice.id)`
   doesn't bite when the customer is already in Bob's queue. If it does, the
   tool's dedup logic needs to swallow the AR error and return the
   already-queued payload instead.

2. **Polymorphic discriminator value for Provider in `Calendar::Event.owner`.**
   `ListAvailableProviders` filters by `owner_type: "Provider::Profile"`. The
   actual stored value needs verification — could be the FQN or a sti-style
   shortname. Quick check during impl.

3. **DeepSeek prompt iteration.** First cassette recording may surface that
   DeepSeek prefers calling `start_walk_in_session` first and getting the
   `provider_busy` error rather than branching on `find_provider`'s
   `currently_busy` field. If so, tighten `BASE_PROMPT` with: "NEVER call
   start_walk_in_session when find_provider reports currently_busy=true."

4. **Service-code passthrough on queue.** When staff picks `(1)` to queue,
   does `queue_customer` get the service codes from the LLM (preserving the
   "for haircut" context as the queue entry title)? The LLM has the
   conversation context — pass them through. The existing `queue_customer`
   already accepts `service_codes`.

5. **Cancel branch.** When staff picks `(3) Cancel`, the LLM replies
   "Cancelled" and the orchestrator's `update_pending` clears pending on the
   non-write reply. No new code, but worth a spec example.

---

## What this does NOT change

- `Assistant::SessionOrchestrator.start!` — still does the same in-session +
  order creation. The new logic only changes WHEN it's called, not what it
  does.
- `Assistant::Tools::StartWalkInSession` — still returns
  `{error: "provider_busy"}` as a defensive fallback if the LLM ever does
  call it with a busy provider. With the new prompt, the LLM should rarely
  hit this path.
- `Assistant::Orchestrator#call` — turn driver pipeline unchanged. The gate
  evaluation gains digit-pick acceptance via the `ConfirmGate` extension; no
  branching needed in the driver itself.
- Existing cassettes — none need re-recording. The new walk-in fallback
  scenario gets new cassettes.

---

## See also

- v3 design spec: `docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`
- v3 implementation plan: `docs/superpowers/plans/2026-05-20-care-connect-v3.md`
- ADR 0014: `docs/adr/0014-llm-orchestrator-architecture.md`
- Existing walk-in feature spec (extend, don't replace): `spec/features/assistant/v3_orchestrator_flows_spec.rb`
