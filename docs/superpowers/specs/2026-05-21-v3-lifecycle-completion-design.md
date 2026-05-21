# v3 Lifecycle Completion Design

**Date:** 2026-05-21
**Branch:** `care-connect-v3-agent`
**Builds on:**
- v3 architecture (`docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`)
- Walk-in availability rule (`docs/superpowers/specs/2026-05-21-walk-in-availability-rule-design.md`)

**Status:** Design

---

## Summary

Closes the two operational gaps surfaced by the e2e tests added on 2026-05-21:

1. **Gap 1** — queued customer cannot be promoted to an in-session because `start_walk_in_session` always creates a *fresh* event, conflicting with `Calendar::Event.verify_customer_uniqueness` when the customer is already queued.
2. **Gap 2** — `finish_session(event_id)` is unreachable from chat because no read tool returns the active session's `event_id` for a customer.

Direction: remove `start_walk_in_session` entirely; the lifecycle becomes a single canonical path — `queue_customer` → `start_queued_session` → `finish_session` — that the LLM composes. Add `find_active_session` to make `finish_session` reachable.

Result: every session goes through `:upcoming → :in_session → :occured`. No backdoor. No state-aware single tool. No tool that does two things.

---

## Motivation

`start_walk_in_session` collapses two logical operations (queue + start) into one atomic write via `Calendar::Event.enqueue_and_start!`. That was convenient when the "fresh walk-in" was the only entry path, but the e2e tests proved this collapses fails the moment a customer is already queued. Same root cause: the tool can't tell the difference between "this is a new customer" and "this customer is queued and a provider just freed up".

Rather than patching `start_walk_in_session` to handle both cases (Direction 2 in the brainstorm — violates the atomic-tool ethos), we make the lifecycle composable: every session start is a two-step LLM turn after confirmation — queue the customer with the provider, then promote the queue entry.

For Gap 2, the `finish_session` tool itself is fine — it just needs a way for the LLM to discover the active event_id. `find_active_session(customer_id)` does exactly that and nothing else.

---

## Architecture

```
Lifecycle transitions and the tools that drive them:

   (none)                                                            ┌─────────┐
      │                                                              │ FRESH   │
      │  queue_customer(customer_id, provider_id?, service_codes?)   │ EVENT   │
      ▼                                                              └─────────┘
   :upcoming                                              ◄────── written by
      │
      │  start_queued_session(event_id, provider_id, service_codes)  ┌─────────┐
      │     (in-place: promotes owner→provider, creates order)       │ NEW     │
      ▼                                                              └─────────┘
   :in_session                                            ◄────── promoted to
      │
      │  finish_session(event_id)
      │     event_id resolved via find_active_session(customer_id)   ┌─────────┐
      ▼                                                              │ FINISHED│
   :occured                                                          └─────────┘
                                                                        (terminal)

Read tools needed at each lifecycle juncture:

  Pre-queue:       find_customer, find_provider, find_service, list_available_providers
  Pre-start:       (same as above) + new find_active_queue_entry? (NO — see open items)
  Pre-finish:      find_active_session(customer_id) ← NEW
  General queue:   list_queue                              (unchanged)
```

---

## Components

### 1. New: `Assistant::Tools::FindActiveSession`

Read tool. Returns the customer's currently `:in_session` event (or error if none).

```ruby
class Assistant::Tools::FindActiveSession < RubyLLM::Tool
  description "Return the customer's active in-session event, if any. " \
              "Use before finish_session to look up the event_id."
  param :customer_id, type: :integer, required: true

  def self.read?  = true
  def self.write? = false

  def execute(customer_id:)
    customer = Customer::Record.find_by(id: customer_id)
    return { error: "customer_not_found" } unless customer

    event = Calendar::Event.status_in_session.where(customer: customer).first
    return { error: "no_active_session" } unless event

    {
      event_id:      event.id,
      event_code:    event.hashid,
      provider_code: event.owner.respond_to?(:code) ? event.owner.code : nil,
      provider_name: event.owner.respond_to?(:full_name) ? event.owner.full_name : nil,
      started_at:    event.starts_at.iso8601,
      service_names: extract_service_names(event)
    }.compact
  end

  private

  def extract_service_names(event)
    return [] unless event.respond_to?(:services)

    event.services.map(&:name)
  rescue StandardError
    []
  end
end
```

Returns one event (a customer should only have one active session at a time per the AR-layer uniqueness validation). If for some reason multiple exist, `.first` picks the oldest — acceptable since multi-active should never happen.

### 2. New: `Assistant::Tools::StartQueuedSession`

Write tool. Promotes a `:upcoming` event in place to `:in_session`, attaches the provider as owner (in case it was previously generic-queue with `Organization` as owner), and creates the `Commerce::Order`. Delegates to a new `Assistant::SessionOrchestrator.start_from_queue!` method for the transactional work.

```ruby
class Assistant::Tools::StartQueuedSession < RubyLLM::Tool
  description "Promote a queued (:upcoming) Calendar::Event to :in_session. " \
              "Use after queue_customer when the chosen provider is available. " \
              "Returns event_code, order_code, summary."
  param :event_id,      type: :integer, required: true,
                        desc: "id of the :upcoming Calendar::Event to promote"
  param :provider_id,   type: :integer, required: true,
                        desc: "provider who will serve this session (may differ from queue's original owner)"
  param :service_codes, type: :array,   required: true,
                        desc: "service codes (≥1)"

  def self.read?  = false
  def self.write? = true

  def execute(event_id:, provider_id:, service_codes:)
    event = Calendar::Event.find_by(id: event_id)
    return { error: "not_found" } unless event
    unless event.status.to_s == "upcoming"
      return { error: "not_queued", current_status: event.status.to_s }
    end

    provider = Provider::Profile.find_by(id: provider_id)
    return { error: "provider_not_found" } unless provider

    services = Catalog::Service.where(code: service_codes)
    missing  = service_codes - services.pluck(:code)
    return { error: "service_unavailable", codes: missing } if missing.any?

    if (busy = busy_event_for(provider, exclude: event))
      return { error: "provider_busy", current_event_code: busy.hashid }
    end

    result = Assistant::SessionOrchestrator.start_from_queue!(
      event: event, provider: provider, services: services.to_a
    )

    {
      event_id:   result[:event].id,
      event_code: result[:event].hashid,
      order_code: result[:order].hashid,
      summary:    "Session #{result[:event].hashid} started: " \
                  "#{event.customer.full_name} with #{provider.full_name} " \
                  "(#{services.map(&:name).join(', ')})"
    }
  end

  private

  def busy_event_for(provider, exclude:)
    # Same pattern FindProvider uses for currently_busy:
    # Calendar::Event ↔ Provider::Profile via polymorphic `owner`.
    Calendar::Event.status_in_session
                   .where(owner_type: "Provider::Profile", owner_id: provider.id)
                   .where.not(id: exclude.id)
                   .first
  end
end
```

The exact `busy_event_for` query mirrors the existing FindProvider availability check from v3 Task 9 (`Provider::Profile.bookings.status_in_session`). Adapt the implementation to that same association.

### 3. New: `Assistant::SessionOrchestrator.start_from_queue!`

Companion to the existing `start!` and `finish!`. Updates an existing `:upcoming` event in-place rather than creating a new one:

```ruby
def self.start_from_queue!(event:, provider:, services:)
  ActiveRecord::Base.transaction do
    event.update!(owner: provider, status: :in_session, starts_at: Time.zone.now)

    order = Commerce::Order.create!(
      created_by: event,
      account: event.customer.account_or_default,  # adapt to existing pattern from start!
      # ... copy line-item creation from existing start! method ...
    )
    services.each do |service|
      order.line_items.create!(product: service, quantity: 1, unit_price_cents: service.price_cents)
    end
    order.update!(status: :pending)
    order.update!(status: :confirmed)
    order.update!(status: :in_progress)

    { event: event, order: order, customer: event.customer, provider: provider }
  end
end
```

The order-creation block should be lifted verbatim from the existing `start!` method (the part *after* the `enqueue_and_start!` call). They share the same line-item shape and state-machine sequence.

### 4. Removal: `Assistant::Tools::StartWalkInSession` + `Assistant::SessionOrchestrator.start!`

Both deleted. The composition `queue_customer` → `start_queued_session` replaces them.

| File | Action |
|---|---|
| `app/domains/assistant/services/assistant/tools/start_walk_in_session.rb` | Delete |
| `spec/domains/assistant/tools/start_walk_in_session_spec.rb` | Delete |
| `Assistant::SessionOrchestrator.start!` method | Delete (replaced by `start_from_queue!`) |
| `Assistant::SessionOrchestrator.start!` spec example (in `session_orchestrator_spec.rb`) | Update — remove the `.start!` example, add a minimal `.start_from_queue!` smoke test |

`Assistant::SessionOrchestrator.finish!` stays — unchanged.

### 5. `Assistant::ToolRegistry` — net +1 tool (10 → 11)

| v3 → walk-in rule | + this change |
|---|---|
| Total tools: 10 (9 v3 + ListAvailableProviders) | Total tools: **11** (10 − StartWalkInSession + StartQueuedSession + FindActiveSession) |

Updated registry:

```ruby
CATEGORY_TOOLS = {
  customer_ops: %i[find_customer create_customer update_customer],
  session_ops:  %i[find_customer find_provider find_service list_queue
                   list_available_providers find_active_session
                   queue_customer start_queued_session finish_session],
  multi:        %i[find_customer create_customer update_customer
                   find_provider find_service list_queue list_available_providers
                   find_active_session
                   queue_customer start_queued_session finish_session],
  out_of_scope: []
}.freeze

TOOL_CLASSES = {
  find_customer:            Assistant::Tools::FindCustomer,
  create_customer:          Assistant::Tools::CreateCustomer,
  update_customer:          Assistant::Tools::UpdateCustomer,
  find_provider:            Assistant::Tools::FindProvider,
  find_service:             Assistant::Tools::FindService,
  list_queue:               Assistant::Tools::ListQueue,
  list_available_providers: Assistant::Tools::ListAvailableProviders,
  find_active_session:      Assistant::Tools::FindActiveSession,
  queue_customer:           Assistant::Tools::QueueCustomer,
  start_queued_session:     Assistant::Tools::StartQueuedSession,
  finish_session:           Assistant::Tools::FinishSession
}.freeze
```

### 6. `Assistant::PromptBuilder::BASE_PROMPT` — rewrite walk-in section

Replace the current Walk-in flow block (added on 2026-05-21) with:

```
Session lifecycle:
- Sessions always flow through queue first. There is NO single "start walk-in"
  tool. To start a session, ALWAYS chain two write tools after confirmation:
    1. queue_customer(customer_id, provider_id, service_codes)
       → returns event_id of the new :upcoming event
    2. start_queued_session(event_id, provider_id, service_codes)
       → promotes that event to :in_session, creates the order
  Emit both tool_use blocks in the same response — start_queued_session takes
  the event_id from queue_customer's return.

- When staff requests a session start ("walk-in John with Alice", "start session
  for John with Alice"):
  * Always look up the customer (find_customer or create_customer) and provider
    (find_provider). Check the provider's currently_busy flag.
  * If provider is NOT currently_busy: propose the queue+start chain. Ask
    "Confirm? (yes/no)".
  * If provider IS currently_busy: present numbered options:
      (1) Queue <customer> for <provider>
      (2) Queue <customer> (any provider)
      (3) Cancel
    On "1", call queue_customer with provider_id set (do NOT chain start_queued_session).
    On "2", call queue_customer with no provider_id.
    On "3", reply "Cancelled." and do nothing.

- When the customer is ALREADY queued (find_queue returns them) and staff says
  "start session for X" or "the provider is ready", skip queue_customer and call
  start_queued_session directly with the existing event_id and the now-available
  provider.

- To finish a session, first call find_active_session(customer_id) to get the
  event_id. Then propose finish_session and ask for confirmation.

- If staff asks to queue with no session start intent ("queue John"), call only
  queue_customer (single write tool, ask for confirm).
```

Preserves the existing read/write/confirm rules block. Adds explicit "compose queue + start in one turn" guidance and the new "to finish, look up first" pattern.

### 7. End-to-end tests — add and update in `spec/domains/assistant/orchestrator_flows_spec.rb`

The existing file has 5 examples:

| Existing | Status |
|---|---|
| Walk-in session end-to-end (`v3_walk_in.yml`) | **Update** — re-record cassette against the new queue+start composition path. May need ID pinning if LLM emits hard IDs. |
| Walk-in with busy provider end-to-end (`v3_walk_in_busy.yml`) | **Unchanged** — uses queue_customer only |
| Queue a customer end-to-end (`v3_queue_customer.yml`) | **Unchanged** |
| Start a queued customer's session end-to-end (`v3_start_queued_session.yml`) | **Update** — flip `pending` → `it`. Re-record cassette using the new `start_queued_session` tool. This is now the canonical "promote" test. |
| Finish in-session customer end-to-end (`v3_finish_session.yml`) | **Update** — re-record so the LLM uses `find_active_session` to get the event_id (no more `Calendar::Event.find_by` stub needed). Cleaner, production-realistic. |

New example to add:

```ruby
describe "Find active session end-to-end" do
  let!(:john)    { create(:customer_record, name: "John Active") }
  let!(:alice)   { create(:provider_profile, name: "Alice Cruz") }
  let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
  let!(:session) do
    # Setup via the new path
    queued = Calendar::Event.create!(customer: john, owner: Organization.current,
                                      starts_at: Time.current).tap do |e|
      e.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
      e.save!(context: :queue)
    end
    Assistant::SessionOrchestrator.start_from_queue!(
      event: queued, provider: alice, services: [haircut]
    )
  end

  it "looks up John's active session via find_active_session",
     vcr: { cassette_name: "features/assistant/v3_find_active_session",
            match_requests_on: %i[method uri] } do
    Assistant::Orchestrator.call(chat: chat, message: "is John still in session?")
    last = chat.reload.assistant_messages.where(role: "assistant").last.content
    expect(last).to match(/Alice/i)
    expect(last).to match(/in[\s-]?session|active|session/i)
  end
end
```

Final test count in this file: **6 examples** (5 updated + 1 new), 0 failures, 0 pending.

The `Calendar::Event.find_by` stub in the existing "Finish in-session customer" example is REMOVED — `find_active_session` makes it unnecessary. That's a structural improvement, not just a passing test.

---

## Data flow examples

### Single-provider walk-in (the canonical happy path)

```
Staff: "walk-in John with Alice for haircut"
Gate → :closed; classifier → :session_ops
Tools loaded: [find_customer, find_provider, find_service, list_queue,
               list_available_providers, find_active_session]   (reads only)

LLM:
  → find_customer(query: "John")    → { id: 42, code: C-X }
  → find_provider(query: "Alice")   → { id: 7,  currently_busy: false }
  → find_service(query: "haircut")  → { code: "HAIRCUT" }
  → "I'll queue John for Alice and start the haircut session.
     Confirm? (yes/no)"
SessionStore: set_pending

Staff: "yes"
Gate → :open
Tools loaded: + [queue_customer, start_queued_session, finish_session]

LLM (single turn, two tool calls):
  → queue_customer(customer_id: 42, provider_id: 7, service_codes: ["HAIRCUT"])
     returns { event_id: 101, queue_position: 1 }
  → start_queued_session(event_id: 101, provider_id: 7, service_codes: ["HAIRCUT"])
     returns { event_code: "E-Q", order_code: "O-X",
               summary: "Session E-Q started: John with Alice (Haircut)" }
  → "Walk-in started — session E-Q for John with Alice."
SessionStore: clear_pending
```

### Promote-an-already-queued customer (closes Gap 1)

```
Initial state: John has event_42 (status :upcoming, queued earlier).
Staff: "the haircut chair just freed up, start John's session with Alice"

Gate → :closed; classifier → :session_ops; reads loaded.
LLM:
  → find_customer(query: "John")  → { id: 42 }
  → list_queue                    → shows John in queue with event reference
  → find_provider(query: "Alice") → { id: 7, currently_busy: false }
  → find_service(query: "haircut") → { code: "HAIRCUT" }
  → "John is in queue (event E-Q). Start session with Alice for haircut?
     Confirm? (yes/no)"
SessionStore: set_pending

Staff: "yes"
Gate → :open
LLM:
  → start_queued_session(event_id: <id from list_queue>, provider_id: 7,
                          service_codes: ["HAIRCUT"])
     returns { event_code: "E-Q", order_code: "O-X", summary: "Session E-Q started..." }
  → "Session started — E-Q. John is now being served by Alice."
```

The same `start_queued_session` tool handles both "fresh walk-in chain" and "promote existing queue entry". The LLM just supplies the appropriate event_id.

### Finish session (closes Gap 2)

```
Initial state: John is currently in_session with Alice (event_42).
Staff: "John's haircut is done"

Gate → :closed; classifier → :session_ops; reads loaded.
LLM:
  → find_customer(query: "John")        → { id: 42 }
  → find_active_session(customer_id: 42)
     returns { event_id: 101, event_code: "E-Q", provider_name: "Alice Cruz",
               started_at: "...", service_names: ["Haircut"] }
  → "Finish John's haircut session with Alice? Confirm? (yes/no)"
SessionStore: set_pending

Staff: "yes"
Gate → :open
LLM:
  → finish_session(event_id: 101)
     returns { event_code: "E-Q", order_code: "O-X", total_cents: 50000,
               summary: "Session E-Q finished, order O-X closed" }
  → "Done. Session E-Q closed, total ₱500.00."
```

No more stubbed `find_by`. The LLM has a clean lookup path.

### List queue (existing tool, unaffected)

Unchanged. `list_queue` returns `:upcoming` events.

---

## Testing strategy

### Unit specs (new)

| Spec | Examples |
|---|---|
| `spec/domains/assistant/tools/find_active_session_spec.rb` (new) | ~5 examples: metadata, happy path, customer_not_found, no_active_session, payload-shape |
| `spec/domains/assistant/tools/start_queued_session_spec.rb` (new) | ~6 examples: metadata, happy path (promotes event + creates order), not_queued (event already in_session), provider_busy, provider_not_found, service_unavailable |
| `spec/domains/assistant/session_orchestrator_spec.rb` (extended) | Add ~3 examples for `.start_from_queue!`: success (event status flips, order created), preserves existing event_id (in-place update), order state ends at `:in_progress` |

### Unit specs (deleted)

| Spec | Reason |
|---|---|
| `spec/domains/assistant/tools/start_walk_in_session_spec.rb` | Tool deleted |

### ToolRegistry / PromptBuilder spec updates

- `spec/domains/assistant/tool_registry_spec.rb` — adjust the `:session_ops` and `:multi` lists: swap `StartWalkInSession` for `StartQueuedSession`, add `FindActiveSession`. Net tool count stays at 10.
- `spec/domains/assistant/prompt_builder_spec.rb` — replace the existing Walk-in-flow assertions with new Session-lifecycle assertions (match on `start_queued_session`, `find_active_session`, and the two-step chain language).

### Orchestrator + feature specs

- `spec/domains/assistant/orchestrator_spec.rb` — the existing "walk-in with busy provider" example uses `queue_customer` only and stays green. Add a new `.call — walk-in fresh: queue+start chain` example asserting the LLM emits both tool calls in one turn.
- `spec/domains/assistant/orchestrator_flows_spec.rb` — see "End-to-end tests" section above. 5 examples → 6, all green, no pending.

### Cassettes — re-record or new

| Cassette | Action |
|---|---|
| `spec/cassettes/features/assistant/v3_walk_in.yml` | Re-record (chain instead of single tool call) |
| `spec/cassettes/features/assistant/v3_start_queued_session.yml` | Re-record (uses new tool) |
| `spec/cassettes/features/assistant/v3_finish_session.yml` | Re-record (uses find_active_session, no stub needed) |
| `spec/cassettes/features/assistant/v3_walk_in_busy.yml` | Unchanged (uses queue_customer only) |
| `spec/cassettes/features/assistant/v3_queue_customer.yml` | Unchanged |
| `spec/cassettes/features/assistant/v3_find_active_session.yml` | NEW |
| `spec/cassettes/assistant/orchestrator/walk_in_busy_provider_pick_queue_for_provider.yml` | Unchanged |
| `spec/cassettes/assistant/orchestrator/walk_in_fresh_chain.yml` | NEW |

---

## Migration / sequence

The order matters because the codebase shouldn't be in a half-broken state mid-task:

1. **Add `Assistant::Tools::FindActiveSession`** (Gap 2 fix, standalone). Spec, register in ToolRegistry. Suite stays green.
2. **Add `Assistant::SessionOrchestrator.start_from_queue!`** + minimal sanity spec. The existing `start!` stays for now — both are present temporarily.
3. **Add `Assistant::Tools::StartQueuedSession`** + spec. Register in ToolRegistry. Suite stays green (StartWalkInSession also still registered — net +2 tools temporarily).
4. **Update `BASE_PROMPT`** to teach the new lifecycle. Suite still green (the existing walk-in tool still exists; the prompt change is content-only).
5. **Re-record affected cassettes** in this order:
   - `v3_walk_in.yml` (LLM now uses the chain)
   - `v3_start_queued_session.yml` (flip pending → it, LLM uses new tool)
   - `v3_finish_session.yml` (LLM uses find_active_session, drop the stub)
6. **Remove `Assistant::Tools::StartWalkInSession`** + its spec + its registry entries. Remove `SessionOrchestrator.start!`. Suite stays green because the cassettes already capture the new path.
7. **Add `find_active_session` e2e example** to `orchestrator_flows_spec.rb` + record `v3_find_active_session.yml`.
8. **Doc updates** — `ARCHITECTURE.md`, `CLAUDE.md` AI Agents section, ADR 0014's "Notable findings" appendix.

Each step is a self-contained commit.

---

## Open items for the implementation plan

1. **The `service_names` field on `find_active_session`'s payload** — depends on whether `Calendar::Event` exposes a `services` association (the v3 Task 10 finding said `Catalog::Service` has no `duration_minutes`; haven't verified service ↔ event linkage exists at all). If not, drop the field rather than empty-array. Verify during impl.

2. **`Commerce::Order#created_by` semantics** in `start_from_queue!` — current `SessionOrchestrator.start!` finds the order via `Commerce::Order.find_by!(created_by: event)`. When we update an event in-place vs create fresh, the `created_by` relation should still hold (event existed, order is created with `created_by: event`). Spec the order linkage explicitly.

3. **LLM reliability on the two-write chain** — multi-tool turns work in v3's read phase but writes in a chain are new ground. The first cassette recording may show DeepSeek calling `queue_customer` then waiting for staff input instead of chaining to `start_queued_session`. Tighten `BASE_PROMPT` with an explicit "emit both in one response" rule if needed.

4. **Provider association for `busy_event_for`** in `StartQueuedSession` — task-9-era finding said `Calendar::Event` lacks an `attendees` association; uses polymorphic `owner`. Use the same pattern as `FindProvider`'s availability check (`Provider::Profile.where.not(id: ...)` via in-session events). No new association required.

5. **Removing `SessionOrchestrator.start!`** — verify no other callers in app code (only the deleted `start_walk_in_session.rb` tool should reference it). Grep before removal.

---

## What this design does NOT change

- `Assistant::ConfirmGate` — digit-pick semantics from the walk-in-rule design stay. Numbered options (1/2/3) still drive the busy-fallback flow.
- `Assistant::Tools::QueueCustomer` — unchanged. Same signature (customer_id, provider_id?, service_codes?). Same dedup. The composition pattern just calls it as step 1 of a chain instead of as a standalone.
- `Assistant::Tools::FinishSession` — unchanged. Same signature. Just becomes practically reachable thanks to `find_active_session`.
- `Assistant::Orchestrator` — turn driver unchanged. The classifier-bypass-on-affirmative-or-option-pick stays from the walk-in-rule design.
- `Assistant::Broadcaster`, `SessionStore`, `CategoryClassifier` — none changed.

---

## See also

- v3 design spec: `docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`
- Walk-in availability rule: `docs/superpowers/specs/2026-05-21-walk-in-availability-rule-design.md`
- ADR 0014: `docs/adr/0014-llm-orchestrator-architecture.md`
- Existing lifecycle e2e spec (the file the user explicitly noted): `spec/domains/assistant/orchestrator_flows_spec.rb`
