# Booking Check-In Tool — Design

**Date:** 2026-07-13
**Status:** Approved

## Problem

`ReAct::BookingAgent` can book, cancel, and reschedule a customer's future
appointment (`Calendar::Event` in `status: :tentative`), but has no way to mark
that the customer has actually arrived. There's no path from a tentative
booking into today's walk-in queue (`status: :upcoming`, which `ReAct::SessionAgent`
and its `start_queued_session`/`finish_session` tools operate on). The
`checkin_at` column on `calendar_events` already exists for this purpose but is
unused (per `app/domains/calendar/ARCHITECTURE.md`: "reserved, not currently
used in queue flow").

## Goals

- A `check_in_booking` tool on `ReAct::BookingAgent` that transitions a
  tentative booking to `status: :upcoming` and stamps `checkin_at`, making it
  visible in today's queue for `SessionAgent` to pick up.
- Only a booking scheduled for **today** can be checked in.
- No schema changes — `checkin_at` already exists.

## Non-goals

- Starting or finishing the resulting session — that stays with
  `SessionAgent`'s `start_queued_session`/`finish_session`.
- Early check-in for a future-dated booking, or late check-in for a past one.
- A dedicated `Event#check_in!` model method — this is a single call site, so
  the two-field update lives inline in the tool (matches `CancelBooking`'s
  directness with `event.status_cancelled!`).

## Design

### 1. Transition semantics

```ruby
event.update!(status: :upcoming, checkin_at: Time.zone.now)
```

Runs through the model's normal (no-context) validations:
- `verify_schedule_availability` re-runs but excludes the event's own `id`
  from its conflict query (`WorkingHourSchedule::ScheduleConflicts#conflicts`),
  so re-validating an unchanged interval is a safe no-op.
- `verify_booked_slot_availability` and `verify_customer_uniqueness` are
  scoped `on: [:queue, :book]` only — skipped here, correctly: check-in must
  not re-contest the capacity slot the booking already reserved at book time.
- `acts_as_list` positioning was already assigned at booking-creation time
  (its `before_create` hook runs after the `before_save` that sets
  `list_date`), so no position/list_date recomputation is needed on check-in.

### 2. New tool: `ReAct::Tools::CheckInBooking`

New file: `app/domains/re_act/agents/tools/check_in_booking.rb`, shaped like
`CancelBooking`/`RescheduleBooking` (`Dry::Monads[:result]`, `Broadcasts`,
`BookingHelpers`).

```ruby
def name = "check_in_booking"
def description = "Check in a customer who has arrived for today's booking, moving it into today's walk-in queue."
# confirmable? left at the Tool base default (false) — additive, low-stakes, matches queue_customer.

def schema
  {booking_code: {type: :string, description: "Booking code (e.g. Qabc123)", required: true}}
end
```

Guards, checked in `#call` only — `#preflight` is a confirmable-tool concern
(per `Domain::Ports::Tool`'s own contract comment: "pre-park validation for
confirmable tools") and this tool isn't confirmable, so it's omitted, matching
`BookAppointment` (also non-confirmable, no `#preflight`):
1. Booking found via `find_booking` (from `BookingHelpers`).
2. `event.status_tentative?` — else `"booking '...' is #{status}, not check-in eligible"`.
3. `event.starts_at.to_date == Date.current` — else `"booking '...' is scheduled for #{date}, not today"`.

On success: `event.update!(status: :upcoming, checkin_at: Time.zone.now)`,
then `broadcast_customer`, `broadcast_provider` (if owner is a
`Provider::Profile`), and `broadcast_session` (it's now queue-visible,
matching `QueueCustomer`'s broadcast set). Returns:

```ruby
Success(
  {
    booking_code: event.hashid,
    customer_code: event.customer_code,
    checkin_at: event.checkin_at.iso8601,
    summary: "Checked in #{event.customer_full_name} — now in today's queue"
  }
)
```

Rescues `ActiveRecord::RecordInvalid` into `Failure[:tool_error, e.message]`,
matching `BookAppointment`/`RescheduleBooking`.

### 3. Agent wiring

- `app/domains/re_act/agents/booking_agent.rb`:
  - Add `tool Tools::CheckInBooking.new`.
  - Extend the class-level `description` to mention check-in.
  - Add role guidance: check-in is additive (call directly, no confirmation),
    and only applies to a booking scheduled **today** — a future-dated
    tentative booking isn't eligible yet.
  - Add a short note that the resulting record now lives in today's queue
    (`SessionAgent`'s territory) — this agent's job stops at reporting the
    check-in.

- `app/domains/re_act/agents/assistant_agent.rb`:
  - Extend `BookingAgent`'s `sub_agent` routing `description` to mention
    check-in, so "the customer arrived" / "check them in" requests route here
    instead of to `SessionAgent`.

### File changes

- `app/domains/re_act/agents/tools/check_in_booking.rb` — new.
- `app/domains/re_act/agents/booking_agent.rb` — register tool, update
  `description` and role text.
- `app/domains/re_act/agents/assistant_agent.rb` — update `BookingAgent`
  sub-agent routing description.

## Testing

- `spec/domains/re_act/agents/tools/check_in_booking_spec.rb`, mirroring
  `cancel_booking_spec.rb`:
  - `it_behaves_like "a ReAct tool port"`.
  - `#call` happy path: tentative booking dated today → `status_upcoming`,
    `checkin_at` set, broadcasts fired, success payload shape.
  - Failure cases: unknown `booking_code`; non-tentative booking; tentative
    booking dated in the future (or past).
- Extend `spec/domains/re_act/integration/booking_agent_smoke_spec.rb` (or add
  a sibling smoke spec) with a check-in flow, following the existing
  VCR-cassette smoke-test pattern used for `books_an_appointment_for_a_named_customer`.

## Risks / open considerations

- None significant — this is an additive, non-destructive status transition
  reusing an existing, already-provisioned column, with no new validation
  contexts or schema changes.
