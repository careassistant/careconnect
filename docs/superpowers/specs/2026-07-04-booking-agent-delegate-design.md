# Booking Agent Delegate — Design

Date: 2026-07-04
Status: draft — pending user review
Scope: the first real consumer of the `ReactAgent::DELEGATES` plugin system
(`docs/superpowers/specs/2026-07-03-react-agent-delegate-plugin-design.md`),
deferred there as "booking/calendar specialist." This spec covers the
booking delegate only — no inventory/product specialist, no Orchestrator
changes.

## Context

The delegate plugin system (registry, recursive `ReactAgent` subclasses,
confirmation bubbling, `MAX_DEPTH = 2`) is fully built and merged. Its only
live entry is `ask_desk` (self-contained `Delegates::Base`). This spec adds
`ask_booking`, a **recursive agent delegate** — a `ReactAgent` subclass with
its own scoped toolbox, prompt, and model — for scheduling a customer's
future appointment.

"Booking" in this app is a `Calendar::Event` — the same model the same-day
walk-in queue uses (`Event.enqueue!`, `status: :upcoming`, `context: :queue`)
— but with `status: :tentative` ("scheduled, not yet checked in"). That
status is defined in the enum but **has no creation path today**:
`Event.enqueue!`/`enqueue_and_start!` both hardcode `context: :queue` and
`starts_at: Time.zone.now`, and `:queue`'s own validation caps `starts_at` at
today's end-of-day. Confirmed by direct research (grep across
app/controllers, app/domains/calendar, app/frontend, specs): no
booking/appointment controller, route, or frontend form exists; the only
"booking"-named frontend code (`BookingRow.jsx`) is UI naming for a
queue-panel row, unrelated. A `book(datetime, duration:)` builder already
exists on the `events` association (`working_hour_schedule.rb:81-83`) but is
dead code — never called anywhere.

The reusable piece: `app/models/concerns/working_hour_schedule.rb`
(`booked_slot_availability`, `blocked?`, `slot_availability`) is
context-agnostic — it never special-cases `:queue`. The `:queue`-only
restriction lives solely in `Calendar::Event`'s validation declarations, not
in this concern. That's what makes a new `:book` context mostly additive.

**One real bug found and fixed during design verification (empirically, via
a temporary patch + scratch spec run against the real DB, then reverted):**
`WorkingHourSchedule::BlockedSchedule#query_calendar_events` — the capacity
check behind `verify_booked_slot_availability` — filters via
`calendar_events.on(datetime)`, a scope that only bounds "before/after this
instant," not "on this specific calendar day." Since walk-in queue bookings
only ever query `Time.zone.now` (always today), this was never visible
before. Booking two different customers with the same provider at the same
time on two *different* Mondays (not today, seven days apart) was rejected
as over-capacity — the check was pooling slot capacity across every future
date sharing a weekday+hour, not per specific date. Confirmed via
`bin/rails runner`/scratch-spec probes against the real DB (reverted after
verification — not part of any commit). Fixed in
`BlockedSchedule#query_calendar_events` by replacing `.on(datetime)` with an
explicit day-overlap filter (§1a below); re-ran the full
`spec/models/concerns/working_hour_schedule_spec.rb` (26 examples, incl. the
existing 3-day multi-day-event-blocking case) plus `queue_customer_spec.rb`
and the `Event.enqueue!`/`enqueue_and_start!` specs against the fix — all
green, zero regressions.

Decisions made during brainstorming (all user-confirmed):

- Scope: create, list/find, cancel, and reschedule bookings — covering
  future, current, and past.
- Shape: a separate `Assistant::BookingAgent` recursive delegate (not tools
  folded into the root's own toolbox).
- Creation flow: **both** an exact-time `book_appointment` tool (reports
  conflict reasons like `QueueCustomer` does) **and** a browsing
  `list_available_slots` read tool, so the agent can proactively suggest
  open times.
- Confirm gating: `book_appointment` is **trusted** (additive, reversible —
  same reasoning as `queue_customer`/`create_customer`); `cancel_booking`
  and `reschedule_booking` are **gated** (destructive/modifying an existing
  commitment — same reasoning as `cancel_queued_customer`/`update_customer`).
- The domain-layer gap (new `:book` validation context + factory) is in
  scope for this project.

---

## 1. Domain layer — `Calendar::Event`

### New validation context `:book`

Add `:book` to the `on:` arrays of the two validations that are already
context-agnostic in their method bodies:

```ruby
with_options unless: -> { validation_context == :create_overlapping_event } do
  validate :verify_booked_slot_availability, on: [:queue, :book]
end

validate :verify_customer_uniqueness, on: [:queue, :book]
```

`verify_schedule_availability` already runs for any context except
`:create_overlapping_event`/`:queue`, so `:book` is covered automatically —
no change needed there. The same-day `starts_at` cap
(`on: :queue`) is left untouched — `:book` never inherits it, which is the
point (future dates must be allowed).

### Date-aware uniqueness check

`verify_customer_uniqueness` currently hardcodes "not done **today**"
(`self.class.not_done.on(Time.zone.now.beginning_of_day)`) — correct for the
walk-in queue, wrong for a future booking. **Do not reuse the `.on()` scope
for the `:book` branch** — it's the same overly-loose "before/after this
instant" filter implicated in the `BlockedSchedule` bug below, and produces
the identical false-positive here (empirically confirmed: it flagged a
customer's booking on one Monday as conflicting with a *different* Monday).
Use an explicit same-day range instead:

```ruby
def verify_customer_uniqueness
  events_not_done = if validation_context == :book
                      self.class.not_done.where(starts_at: starts_at.all_day)
                    else
                      self.class.not_done.on(Time.zone.now.beginning_of_day)
                    end
  events_not_done = events_not_done.where.not(id: id) if persisted? && id?
  # ... existing errors.add(:customer, :already_booked, ...) unchanged
end
```

(`:queue`'s own branch is untouched — same `.on()` call as today, zero
behavior change for the walk-in path.) This means: a customer can hold
bookings on different future days, but not two overlapping/duplicate
bookings on the same day with the same provider — symmetric with the
walk-in rule, just keyed off the booking's own date instead of "today."
Verified empirically: same customer+provider on two different future
Mondays now succeeds; same customer+provider twice on the same day is
still rejected.

### `Event.book!` factory

Mirrors `enqueue!`, but future-dated and `tentative`:

```ruby
def self.book!(customer:, provider:, starts_at:, ends_at: nil, title: nil)
  transaction do
    resolved_title = title.presence || Customer.t(:appointment, name: customer.full_name)
    event = new(customer: customer, owner: provider, starts_at: starts_at, ends_at: ends_at)
    event.with_details(title: resolved_title)
    event.status = :tentative
    event.save!(context: :book)
    event
  end
end
```

(`queue_with_details` sets `status: :upcoming` and calls `with_details` —
`book!` needs the tentative status instead, so it calls `with_details`
directly rather than reusing `queue_with_details`.)

Reschedule reuses the same context: load the existing tentative event by
hashid, reassign `starts_at`/`ends_at`, `save!(context: :book)` — the
uniqueness check already excludes the record's own id when persisted.

### Per-specific-date slot capacity fix (`BlockedSchedule`)

`app/models/concerns/working_hour_schedule/blocked_schedule.rb`'s
`query_calendar_events(datetime)` — the query behind
`verify_booked_slot_availability`'s capacity check — currently reads:

```ruby
def query_calendar_events(datetime)
  calendar_events.on(datetime).max_date(max_future_date)
end
```

`.on(datetime)` only bounds "starts at-or-after this instant OR ends
at-or-before this instant" — it does **not** scope to datetime's specific
calendar day. Grouped afterward by `config_blocked_hours` purely by weekday
symbol (`:mon`, `:tue`, …) and fed into the `working_hours` gem's
inherently-recurring config format, the net effect is a capacity pool
shared across **every future date sharing that weekday+hour**, not one
scoped to the exact date queried — invisible until now because the walk-in
queue only ever queries `Time.zone.now` (always today, i.e., always one
date). Fix — replace with an explicit day-overlap filter (multi-day events
still match correctly, since the filter is a range overlap, not an equality
check):

```ruby
# Events overlapping datetime's specific calendar day — NOT `.on(datetime)`,
# which only bounds "before/after this instant" and pools capacity across
# every future date sharing the same weekday+time. Multi-day events (a
# 3-day block starting yesterday) still match via the range overlap.
def query_calendar_events(datetime)
  calendar_events.where(ends_at: datetime.beginning_of_day..)
    .where(starts_at: ..datetime.end_of_day)
    .max_date(max_future_date)
end
```

`query_calendar_events` is private to `BlockedSchedule` and called from
nowhere else (confirmed via grep) — this is a contained, low-blast-radius
change. Verified empirically against the real DB (temporary patch + scratch
spec, reverted after): the full existing
`spec/models/concerns/working_hour_schedule_spec.rb` suite (26 examples,
including the pre-existing 3-day multi-day-blocking case and the
different-date-is-available case) stays green, plus `queue_customer_spec.rb`
and both `Event.enqueue!`/`enqueue_and_start!` specs (42 examples total) —
zero regressions. And the target bug is fixed: booking the same
provider/time on two different Mondays (7 days apart) now succeeds where it
previously raised `ActiveRecord::RecordInvalid` for a bogus capacity
conflict.

---

## 2. Tools — `Assistant::BookingAgent::Tools::*`

Kept out of the shared `Assistant::Tools::*` / `ToolRegistry` namespace —
that registry also feeds Orchestrator's category classifier for unrelated
purposes, and mixing booking in would be scope creep. All subclass the
existing `Assistant::Tools::Base` (read?/write?/trusted?/cashier_required?
contract, arg sanitization) unchanged.

| Tool | read?/write?/trusted? | Behavior |
|---|---|---|
| `BookAppointment` | write, **trusted** | `customer_code:`, `provider_code:`, `starts_at:`, optional `duration:`/title text. Calls `Event.book!`; on conflict returns the same shaped errors as `QueueCustomer` (`slot_limit` with `hour_slot`, `blocked`, `already_booked`) so the LLM can renegotiate a time rather than retry blindly. |
| `ListAvailableSlots` | read | `provider_code:`, a single date. Probes each hour within the provider's working-hour block(s) for that weekday via `provider.events.booked_slot_availability(candidate)` (the exact same check `book_appointment` will hit), returning the ones that succeed (bounded, first 10). |
| `ListBookings` | read | `customer_code:` and/or `provider_code:`, optional `status:`/date-range filter. Covers past (`occured`/`cancelled`), current (`in_session`), and future (`tentative`/`upcoming`) — returns the same kind of summary shape `ListQueue` does. |
| `CancelBooking` | write, **gated** | `booking_code:` → `status_cancelled!`. Same shape as `CancelQueuedCustomer`. |
| `RescheduleBooking` | write, **gated** | `booking_code:`, new `starts_at:` (+ optional `duration:`) → re-validates via `:book` context, surfacing the same conflict errors as `BookAppointment`. |

`booking_code` is the event's existing `hashid` (prefix `Q`, same code space
walk-in sessions already use — one model, one code space, no new prefix).

---

## 3. Agent + prompt wiring

New files, mirroring `react_agent.rb`'s own layout:

- `app/domains/assistant/services/booking_agent.rb` —

  ```ruby
  module Assistant
    class BookingAgent < ReactAgent
      TOOLBOX   = {
        book_appointment: Tools::BookAppointment,
        list_available_slots: Tools::ListAvailableSlots,
        list_bookings: Tools::ListBookings,
        cancel_booking: Tools::CancelBooking,
        reschedule_booking: Tools::RescheduleBooking
      }.freeze
      DELEGATES = {}.freeze

      DESCRIPTION = <<~DESC.freeze
        Delegate to the booking specialist to schedule, view, cancel, or
        reschedule a customer's future appointment (not today's walk-in
        queue — that stays on your own queue_customer/start_queued_session
        tools). Arguments: query: string — the booking request, in natural
        language.
      DESC

      ELICITATION = <<~ELICIT.freeze
        Example — delegating a future appointment request (free-text query, not structured args):
        Request: book Bob with Alice next Tuesday at 2pm
        {"thought": "A future date, not today's queue — delegate to booking.", "action": "ask_booking", "action_input": {"query": "Book Bob with Alice next Tuesday at 2pm"}, "answer": ""}
        Observation: {"message": "Booked — Bob with Alice, Tue Jul 14, 2:00 PM (Q8PZ8).", "status": "done"}
        {"thought": "Booking confirmed.", "action": "final_answer", "action_input": "", "answer": "Booked Bob with Alice for Tue Jul 14 at 2:00 PM (Q8PZ8)."}
      ELICIT

      class << self
        def toolbox     = TOOLBOX
        def delegates   = DELEGATES
        def step_agent  = StepAgent
        def elicitation = ELICITATION
      end
    end
  end
  ```

  No changes needed to `react_agent.rb`, `delegation.rb`, or
  `confirmation.rb` — the subclass-configuration surface added by the
  plugin system already covers this entirely.

- `app/domains/assistant/services/booking_agent/tools/*.rb` — the 5 tools
  above.
- `app/domains/assistant/services/booking_agent/step_agent.rb` — same shape
  as `ReactAgent::StepAgent` (model, schema, `instructions { Prompt.build }`),
  pointed at `BookingAgent::Prompt`.
- `app/domains/assistant/services/booking_agent/prompt.rb` — its own
  `Prompt.build`, reusing `Assistant::ReactAgent::Prompt.tool_descriptions`
  (already parameterized to accept any toolbox — no duplication) for the
  tool list, with booking-specific worked examples: a slot-conflict retry,
  a cancel confirm/cancel round trip, and a reschedule.

Root registration (`react_agent.rb`):

```ruby
DELEGATES = {ask_desk: Delegates::Desk, ask_booking: BookingAgent}.freeze
```

### Root-prompt elicitation

`Prompt.delegate_elicitations` already iterates `DELEGATES` calling
`.elicitation` on each entry generically (nil-safe — `ReactAgent.elicitation`
defaults to `nil`), a mechanism built for `Delegates::Base` subclasses but
usable by any registry entry. `BookingAgent.elicitation` supplies one
worked example teaching the root model to distinguish "book an appointment
for next Tuesday" (→ `ask_booking`) from same-day queue requests (→ its own
`queue_customer` chain) — no framework change required.

---

## 4. Testing

Following existing conventions (`rspec-patterns` skill, real DB records over
mocks):

- **`spec/models/calendar/event_book_spec.rb`** (mirrors the existing
  `event_enqueue_spec.rb`/`event_enqueue_and_start_spec.rb` one-file-per-
  factory-method convention) — `Event.book!` happy path, the `:book`
  context's slot/schedule validations, and the date-aware uniqueness fix
  (two future bookings on different days succeed; two on the same day with
  the same provider collide).
- **`spec/models/concerns/working_hour_schedule_spec.rb`** (extend) — the
  `BlockedSchedule` per-specific-date fix's edge case: booking the same
  provider/time on two *different* dates sharing the same weekday must NOT
  conflict (this is the scenario that exposed the bug — regresses silently
  without a dedicated test, since every other case in this file uses dates
  that happen to fall on different weekdays).
- **Tool specs** per tool (`spec/domains/assistant/booking_agent/tools/*_spec.rb`)
  — real `Calendar::Event`/`Customer::Record`/`Provider::Profile` records,
  asserting the exact returned shapes (success and each conflict error).
- **`spec/domains/assistant/booking_agent_spec.rb`** — deterministic
  `Chat#ask` stubs (no VCR), reusing the harness pattern already proven in
  `spec/domains/assistant/react_agent/delegates_spec.rb` (`stub_asks`,
  `step_response`/`final_answer_response`): the root delegating to
  `ask_booking`, a full book/list/cancel/reschedule round trip, the
  slot-conflict retry, and the gated cancel/reschedule confirm-bubbling
  round trip (delegate's own gate fires → root asks staff once → yes/no
  routes back down) — this last part is pure re-exercise of already-tested
  framework behavior with a real toolbox instead of `FakeBooking`, so it's
  confirmation the wiring is correct, not new mechanism.
- Root `react_agent_flows_spec.rb` stays untouched/green — adding a
  `DELEGATES` entry does not change `ask_desk`'s behavior, and the plugin
  system's prompt-generation is already proven byte-stable under additions.

## Out of scope (deferred)

- Inventory/product specialist (the plugin system's other named deferred
  consumer) — its own spec.
- Any UI/frontend surface for bookings (no existing booking/appointment
  frontend component was found) — this spec is chat-agent-only.
- Turning a `tentative` booking into an actual walk-in session on the day
  (check-in flow) — out of scope; the existing `queue_customer`/
  `start_queued_session` chain is untouched, and this spec doesn't wire a
  same-day tentative booking into that chain.
- Recurring/repeating bookings.
- Any change to `Orchestrator` or its category classifier.
