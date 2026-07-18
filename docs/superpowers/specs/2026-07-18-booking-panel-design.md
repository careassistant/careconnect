# Booking Panel — Design

**Date:** 2026-07-18
**Status:** Approved

## Problem

The chat app's right-hand panel rail (`Queue`, `Register`, `Providers`, `Analytics`) has an `Analytics` panel that has always been a "Coming soon" placeholder (`app/frontend/features/Chat/AnalyticsPanel/index.jsx`). Staff have no calendar-style view of upcoming bookings — the only way to see what's scheduled is to ask the chat assistant. `Calendar::Event` already models future bookings as `status: :tentative` (see `app/domains/calendar/models/event.rb`), and `checkin_at` marks a booking that's arrived but not yet started its session (`status: :upcoming`).

## Goals

- Replace the `Analytics` panel with a `Booking` panel: a read-only, calendar-style agenda of upcoming bookings, viewable by Month / Week / Day, org-wide across all providers, color-coded per provider.
- Data arrives live over the existing ActionCable pipe (`Assistant::ChatChannel`), the same mechanism every other panel already uses — no new REST endpoint.
- No new interactions beyond browsing: clicking a row expands it in place for detail; no create/edit/cancel from this panel.

## Non-goals

- Booking creation, rescheduling, or cancellation from the UI (chat assistant remains the only booking-management surface).
- Per-provider filter/isolation UI (all providers shown together; a future iteration could add a filter, not built here).
- A jump-to-date picker or "Today" button (plain prev/next + range label navigation only).
- Any change to `Calendar::Event`'s validation, state machine, or existing tools' business logic beyond adding one broadcast call each.

## Design

### 1. Visible-row scope

A booking is visible on the panel when:

```ruby
status_tentative? || (status_upcoming? && checkin_at.present?)
```

This includes not-yet-arrived bookings and arrived-but-not-yet-started bookings, while excluding plain walk-in queue entries (`status: :upcoming` with no `checkin_at` — queued directly via `enqueue!`, never booked) and anything cancelled/occurred/in-session.

New `Calendar::Event` scope:

```ruby
scope :booking_panel, -> {
  status_tentative.or(status_upcoming.where.not(checkin_at: nil))
}
```

### 2. New `to_string :booking` payload

Alongside the existing `:event`, `:queue`, `:chat` variants, add a `:booking` variant exposing what the agenda needs — raw ISO timestamps and raw `status` (not the human `schedule`/`queue_status` strings other variants use), since the client groups/sorts/filters programmatically:

```ruby
to_string :booking,
  locale: false,
  attributes: [
    :event_id,
    :starts_at,
    :ends_at,
    :status,
    :checkin_at,
    :customer_full_name,
    :pro_full_name,
    :pro_code,
    :service
  ]
```

(`pro_code` is new — not currently exposed on any `to_string` variant — needed client-side as the stable color key.)

### 3. Broadcast plumbing

Extends the existing per-turn buffered-broadcast mechanism (`ReAct::Broadcaster` → `Assistant::ChatChannel` → `CareAppContext`), the same path `customers`/`providers`/`sessions`/`orders` already use. No new channel, no new REST endpoint.

- `ReAct::Broadcaster` (`app/domains/re_act/models/broadcaster.rb`): add `attribute :bookings, default: []`, and in `build_json`:
  ```ruby
  json.bookings persisted_bookings.map(&:to_string_hash_booking) if persisted_bookings.any?
  ```
- `ReAct::Tools::Broadcasts` (`app/domains/re_act/agents/tools/broadcasts.rb`): add
  ```ruby
  def broadcast_booking(event)
    return if event.in?(Broadcaster.bookings)

    Broadcaster.bookings << event
  end
  ```
- Call `broadcast_booking(event)` from every tool that mutates a `Calendar::Event`'s membership in the `booking_panel` scope:
  - `Tools::BookAppointment#call` (`app/domains/re_act/agents/tools/book_appointment.rb`) — after `Calendar::Event.book!`.
  - `Tools::CancelBooking#call` (`app/domains/re_act/agents/tools/cancel_booking.rb`) — after `event.status_cancelled!`.
  - `Tools::RescheduleBooking#call` (`app/domains/re_act/agents/tools/reschedule_booking.rb`) — after the reschedule update.
  - `Tools::CheckInBooking#call` (`app/domains/re_act/agents/tools/check_in_booking.rb`) — after `event.update!(status: :upcoming, checkin_at: ...)`. This tool already calls `broadcast_customer`/`broadcast_provider`/`broadcast_session`; `broadcast_booking` is the one addition needed here.

  A client that already holds a booking gets its record refreshed with the new `status`/`checkin_at` on any of these; since the panel always re-filters to the `booking_panel` scope at render time, a booking that becomes ineligible (cancelled, or checked-in-then-started) simply drops out of view on the next broadcast — no separate removal/tombstone message needed.

- `Assistant::BroadcastOnSubscribeJob#careapp_context` (`app/domains/assistant/jobs/broadcast_on_subscribe_job.rb`): add
  ```ruby
  json.bookings Calendar::Event.booking_panel.where(starts_at: ..90.days.from_now).map(&:to_string_hash_booking)
  ```
  to seed the panel on initial connect. The 90-day horizon bounds payload size; it's an implementation judgment call, not user-facing.

### 4. Frontend

**`CareAppContext.jsx`:** add `bookings` state (`List`), merged via the existing `updateCollection` helper on channel receipt — identical pattern to `customers`/`providers`/`orders`.

**New directory `app/frontend/features/Chat/BookingPanel/`:**

- `index.jsx` — top-level panel component. Reads `bookings` from `useCareApp()`. Local state: `viewMode` (`"day" | "week" | "month"`, default `"week"`) and `currentDate` (default: today). Renders header nav (`< Week of Jul 18–24 >` + Day/Week/Month segmented toggle, prev/next arrows only — no "Today" button, no date picker) and `<BookingAgenda>`.
- `BookingAgenda.jsx` — given the full `bookings` list, `viewMode`, and `currentDate`: computes the active date range, filters to rows matching the scope in §1 whose `starts_at` falls in range, groups by calendar day (using `dayjs`, already a project dependency), and renders a day-header + `<BookingRow>` list per day. Renders an empty state ("No bookings scheduled this week") when nothing matches.
- `BookingRow.jsx` — compact row: time, a small colored dot keyed to `pro_code` (stable color via a fixed palette cycling on a hash of the code), customer name, service/title. Click toggles inline expansion showing provider full name, duration (`ends_at - starts_at`), and booking code (`event_id`). No navigation, no mutation.

**`App.tsx`:** remove the `analytics` route and `AnalyticsPanel` import; add `<Route path="bookings" element={<BookingPanel />} />`.

**`RightRail/index.jsx`:** replace the Analytics `RailIcon` (icon + route + badge) with a Bookings one — calendar icon, `to="/bookings"`, badge = count of visible bookings (per §1 scope) starting within the next 7 days.

## Testing

**Backend:**
- Model spec: `Calendar::Event.booking_panel` — includes tentative and upcoming+checkin_at rows; excludes plain upcoming (no checkin_at), cancelled, occurred, in_session.
- Model spec: `to_string_hash_booking` shape and attribute values.
- `BroadcastOnSubscribeJob` spec: asserts `bookings` key present, correctly scoped, horizon-bounded.
- Tool specs (`book_appointment_spec.rb`, `cancel_booking_spec.rb`, `reschedule_booking_spec.rb`, `check_in_booking_spec.rb`): extend each to assert `broadcast_booking` fires on success.

**Frontend (Jest + RTL):**
- `BookingAgenda`: groups a bookings fixture by day; filter correctness (tentative in, upcoming+checkin_at in, plain upcoming out, cancelled out, out-of-range dates out).
- View toggle + prev/next navigation: changes the active range and re-filters accordingly.
- `BookingRow`: stable color per `pro_code` across renders; click expands/collapses detail without side effects.
- Empty state renders when no bookings fall in range.
- Routing: `/bookings` renders `BookingPanel`; no `/analytics` route or rail icon remains.

**Manual verification:** `bin/dev`, open the panel, book an appointment via chat and confirm it appears live without refresh; check in a today-dated booking and confirm it stays visible (now upcoming+checkin_at) until its session actually starts or it's cancelled.

## Edge cases

- Events with no `ends_at` (defaults via `Event#compute_ends_at`) render fine using the derived value — no special-casing needed.
- ActionCable disconnects: panel shows last-known state, same as every other panel today; no new reconnection handling required.
- A booking whose `starts_at` predates "now" but is still today (customer hasn't arrived yet) still shows in Day/Week view for today — the scope in §1 has no `starts_at > now` cutoff, only date-range filtering by the active view.

## Risks / open considerations

- The 90-day seed horizon is arbitrary; revisit if a tenant books further out routinely.
- `broadcast_booking` needs to be added to four existing tool files — small, mechanical, but touches code outside this feature's new files; call out explicitly in the implementation plan so it isn't missed.
