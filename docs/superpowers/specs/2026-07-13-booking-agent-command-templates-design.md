# Booking Agent Command Templates — Design

**Date:** 2026-07-13
**Status:** Approved

## Problem

The chat box's "quick command" system (`app/frontend/features/Chat/Box/useCommandTemplates.js`)
gives staff slot-fillable text templates (e.g. `queue customer [name] for
[provider]`) for today's walk-in queue and session actions, but has no
templates for `ReAct::BookingAgent`'s four future-appointment tools:
`book_appointment`, `cancel_booking`, `reschedule_booking`, and
`check_in_booking` (added earlier this session — see
`2026-07-13-booking-checkin-tool-design.md`). Staff must type these requests
as free-form prose today.

## Goals

- Quick-command templates for all 4 `BookingAgent` write tools, in the
  chat box's always-available tier (no checked-in-cashier requirement —
  booking a future appointment isn't a walk-in-queue operation).
- A real popup date/time picker for `book_appointment`'s and
  `reschedule_booking`'s date/time slot, defaulting to today's live
  available times for the relevant provider, with a "zoom out" to a month
  calendar for future dates. Past dates/times are not selectable.
- The picked date/time renders as a focusable, backspace-deletable chip
  inline in the message, not raw text — reopening the same popup when
  clicked/focused.
- A slot for `cancel_booking`/`reschedule_booking`/`check_in_booking`'s
  shared `booking_code` argument that disambiguates a customer's multiple
  tentative bookings by date, not just name.

## Non-goals

- A "transfer this booking to a different provider" template/tool.
  `BookingAgent` has no such capability today (`reschedule_booking` only
  takes `starts_at`/`duration_minutes`, never a new `provider_code`) —
  reassigning a future appointment's provider today means cancel + rebook,
  which is existing behavior this feature doesn't change. (Not to be
  confused with `SessionAgent`'s `transfer_customer`, which moves a
  *queued* customer between providers — a different, already-built
  feature.)
- A backend "starts_at must be in the future" validation on
  `Calendar::Event`. Confirmed there isn't one today (the one future/past
  comparison that exists is `on: :queue` only, i.e. today's walk-ins) —
  this feature deliberately leaves that gap as-is. Disabling past
  dates/times is a **picker-level UX guard only**; someone could still
  reach a past `starts_at` via other paths (raw typed text, a stale popup
  confirmed late). Explicitly decided, not an oversight.
- A `duration_minutes` slot on the book template — defaults to the tool's
  own 60-minute default. Staff can still type extra text manually for a
  nonstandard duration; not worth a 5th slot for a rarely-needed override.
- Day-level availability precompute for the calendar "zoom out" view (e.g.
  greying out fully-booked days). It's a plain calendar; picking any future
  day re-fetches that day's time grid.

## Design

### 1. Backend: `Calendar::Event#to_string :chat`

Add `:schedule` to the existing attribute list
(`app/domains/calendar/models/event.rb`), reusing the existing `#schedule`
method. No new logic — just exposes an already-computed string to the chat
JSON payload, so a customer's tentative bookings render as e.g. `"Carl
Booking #Qabc123 (Jul 15, 2026 10:00 AM - 11:00 AM)"` instead of being
indistinguishable by name+code alone.

### 2. Backend: shared slot-availability service + new endpoint

**Extract `WorkingHourSchedule::AvailableSlots`** — the exact
provider+date → open-hourly-slots computation currently duplicated
byte-for-byte between `app/domains/re_act/agents/tools/list_available_slots.rb`
and the legacy `app/domains/assistant/services/booking_agent/tools/list_available_slots.rb`.
New service lives alongside the existing `SlotAvailability`/
`AvailableSchedule`/`BlockedSchedule` classes in
`app/models/concerns/working_hour_schedule/`, called by BOTH tools (behavior
unchanged, still capped at `.first(10)` for the ReAct/legacy tools — that
cap was LLM-context-specific) and the new endpoint below (uncapped).

**New endpoint:** `GET /api/providers/:provider_id/available_slots?date=YYYY-MM-DD`

- New `API::Providers::AvailableSlotsController`, matching the existing
  `API::Providers::WorkingHoursController` pattern exactly: inherits
  `API::BaseController`'s Devise session auth + tenant-switch
  `before_action`, provider resolved via
  `Provider::Profile.find_by!(code: params[:provider_id])` (404 via the
  existing `render_error` helper on `RecordNotFound`).
- Route added under the existing `resources :providers` block in
  `config/routes/api.rb`, sibling to `working_hours`.
- Response: `{ provider_code:, date:, slots: [iso8601_datetime, ...] }` —
  open slots only (same semantics as the existing tool), uncapped.

### 3. Frontend: data layer

In `useCommandTemplates.js`:
- `all_customers`: `customers.map(c => [c.name, c.id].join(" #"))` — for
  `book_appointment`'s customer slot (any existing customer, mirroring how
  `all_providers` already works for `providers`).
- `tentative_bookings`: `filterCustomersByBookings(customers, "Tentative",
  (booking, customer) => [customer.name, booking.queue_id].join(" #") + \`
  (${booking.schedule})\`)` — the shared booking-code slot for
  cancel/reschedule/check-in.
- `tentativeBookingProviderCodes`: a parallel `{ [queue_id]: pro_code }`
  lookup built from the same `Tentative` bookings — not shown to the user;
  feeds the date/time picker's provider resolution for `reschedule_booking`
  (see 4c).

New `useAvailableSlots(providerCode, date)` hook (same location/pattern as
the existing `app/frontend/features/Provider/WorkingHours/useWorkingHours.ts`):
`useQuery` wrapping `apiFetch(/api/providers/${providerCode}/available_slots?date=${date})`,
keyed `["provider", providerCode, "available-slots", date]`.

### 4. Frontend: the date/time chip + popup

**4a. `DateTimeSlotNode`** — a new Lexical `DecoratorNode`
(`app/frontend/features/Chat/Box/nodes/DateTimeSlotNode.jsx`), registered in
the Lexical editor config alongside existing nodes. Carries structured data
(`{ isoDateTime: string | null }`), not text; renders the chip (or an empty
`[date & time]` ghost state) via its own React component. `SubmitPlugin`'s
message-building step resolves any `DateTimeSlotNode` to its plain ISO
string at send time — the outgoing `perform("ask", { message: text })` call
is otherwise unchanged, and every other slot (customer/provider/booking)
stays exactly as it works today (plain autocompleted text).

**4b. `DateTimePickerPlugin.jsx`** — new Lexical plugin, sibling to
`AutocompletePlugin`/`SuggestionCards` (same established "plugin as
composer child, `useLexicalComposerContext()`" pattern — no new Lexical
plumbing). Activates when a `DateTimeSlotNode` is focused/selected. Popup
renders via Catalyst's existing `Popover`/`PopoverPanel` (anchored to the
node's DOM element — reuses the app's existing anchored-popover
infrastructure, no new positioning logic).

**4c. Provider resolution — differs per template:**
- `book_appointment`: provider is already-typed literal `#P<code>` text
  earlier in the same message (from the `all_providers`-sourced slot). The
  plugin regexes the last `#P[A-Za-z0-9]+` out of the message text so far.
  Safe here since these are single-purpose generated sentences, not
  free-form prose.
- `reschedule_booking`: no provider text in that template
  (`reschedule booking {booking} to {new date & time}`) — the plugin
  extracts the `#Q<code>` the booking slot resolved to and looks it up in
  `tentativeBookingProviderCodes` (3) instead.
- `check_in_booking` has no date/time slot at all — check-in doesn't take a
  new time, so provider resolution is moot for it.

**4d. Popup internals:**
- **Time view** (default): calls `useAvailableSlots(providerCode,
  selectedDate)`, renders returned ISO times as a grid; client-side filters
  out any time `<= now` (the picker-level-only past-time guard — see
  Non-goals).
- **Calendar view** ("zoom out" link): plain month calendar, every day
  `< today` disabled/struck-through, `>= today` clickable. Picking a day
  switches back to the time view for that day, re-triggering
  `useAvailableSlots` with the new date.
- **Confirm** writes the picked ISO datetime into the `DateTimeSlotNode`,
  closes the popup, renders the chip.

**4e. Chip interactions:**
- Click/focus → reopens the same popup, pre-filled to the chip's current
  value, anchored under the chip.
- Backspace with cursor immediately after the chip → **select-then-delete**:
  first press highlights the chip as a unit (not yet deleted, guards
  against an accidental single-keystroke slip right after confirming a
  date), second press deletes it and reverts the node to its empty
  `[date & time]` state. Standard Lexical atomic-node deletion pattern
  (`KEY_BACKSPACE_COMMAND` handling scoped to this node type).

### 5. The 4 templates

All added to `useCommandTemplates()`'s always-available `commandTemplates`
tier (not the checked-in-cashier-only tier):

1. **book_appointment**: `book {customer} with {provider} for {date & time}`
   — customer from `all_customers`, provider from `all_providers`, date/time
   is a `DateTimeSlotNode`.
2. **cancel_booking**: `cancel booking {booking}` — booking from
   `tentative_bookings`.
3. **reschedule_booking**: `reschedule booking {booking} to {new date & time}`
   — booking from `tentative_bookings`, date/time is a `DateTimeSlotNode`
   (provider resolved per 4c).
4. **check_in_booking**: `check in booking {booking}` — booking from
   `tentative_bookings`, no date/time slot.

### File changes

- `app/domains/calendar/models/event.rb` — add `:schedule` to `to_string :chat`.
- `app/models/concerns/working_hour_schedule/available_slots.rb` — new,
  extracted shared service.
- `app/domains/re_act/agents/tools/list_available_slots.rb` — calls the
  extracted service; behavior/interface unchanged.
- `app/domains/assistant/services/booking_agent/tools/list_available_slots.rb`
  — same, calls the extracted service.
- `app/controllers/api/providers/available_slots_controller.rb` — new.
- `config/routes/api.rb` — new nested route.
- `app/frontend/features/Chat/Box/useCommandTemplates.js` — 4 new
  templates + `all_customers`/`tentative_bookings`/
  `tentativeBookingProviderCodes` derived lists.
- `app/frontend/features/Chat/Box/nodes/DateTimeSlotNode.jsx` — new.
- `app/frontend/features/Chat/Box/DateTimePickerPlugin.jsx` — new.
- `app/frontend/features/Chat/Box/useAvailableSlots.js` — new. Lives with
  the other new chat-box-specific files (`DateTimeSlotNode.jsx`,
  `DateTimePickerPlugin.jsx`) rather than under
  `app/frontend/features/Provider/` alongside `useWorkingHours.ts`, since
  it's a booking-picker concern, not a general provider-management one.
- `app/frontend/features/Chat/Box/index.jsx` (or wherever the Lexical
  editor's node list / plugin tree is composed) — register the new node +
  plugin.
- `SubmitPlugin.jsx` — resolve `DateTimeSlotNode` → ISO string at send time.

## Testing

- **Backend:** spec for `WorkingHourSchedule::AvailableSlots` (real DB,
  working hours + booked events); request spec for
  `API::Providers::AvailableSlotsController` (auth required, tenant-scoped,
  404 on unknown provider code, JSON shape); existing
  `list_available_slots_spec.rb` (ReAct tool) re-run to confirm unchanged
  behavior after the extraction.
- **Frontend:** Jest+RTL specs for `DateTimeSlotNode`/`DateTimePickerPlugin`
  (chip vs empty state, popup open/close, calendar zoom, select-then-delete
  backspace) and `useAvailableSlots` (mocked `apiFetch`); extend
  `useCommandTemplates.test.js` for the 4 new templates' segment shapes and
  the 3 new derived lists.
- No new live-LLM smoke test — this feature only changes how the *text*
  reaches the agent (chip → ISO string, same as typed text), not the
  agent's handling of it. Existing `book_appointment`/`cancel_booking`/
  `reschedule_booking`/`check_in_booking` tool-level and smoke coverage is
  unaffected.

## Risks / open considerations

- `DateTimeSlotNode` is new Lexical machinery for this codebase (the first
  `DecoratorNode`, vs. every existing plugin working purely with
  text/ghost-text). Real but bounded — Lexical's decorator-node API is
  standard/documented, and positioning/plugin-registration reuse existing
  patterns (Catalyst popovers, sibling-plugin composition).
- Regex-extracting `#P<code>`/`#Q<code>` from message text so far (4c) is
  coupled to the exact literal wording of the `book_appointment`/
  `reschedule_booking` templates. If those templates' literal segments
  change later, the extraction regex needs to move with them — acceptable
  today since both live in the same file, but worth a code comment linking
  them.
- Past-date/time exclusion is picker-only (see Non-goals) — a conscious,
  explicitly-decided gap, not a bug.
