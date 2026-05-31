# Mark Provider Unavailable (attendance_ops extension) — Design

**Date:** 2026-05-31
**Domain:** `app/domains/assistant` (tool + agents), `app/domains/calendar` (Schedule), `app/domains/provider`, `app/domains/commerce` (guarantee)
**Status:** Approved for planning
**Builds on:** `docs/superpowers/specs/2026-05-30-provider-daily-commission-guarantee-design.md` (the `attendance_ops` category + `mark_provider_late` tool)

## Goal

Add an AI agent tool that marks a provider **unavailable for a day** — reason **absent / sick / emergency leave**. An unavailable provider cannot receive customers that day and forfeits the daily commission guarantee.

## Decisions

| Aspect | Decision |
|---|---|
| Tool | One write tool `mark_provider_unavailable(query, reason, date?)`; `reason ∈ {absent, sick, emergency_leave}` |
| Reason behavior | **Identical** for all three — block availability AND forfeit the daily guarantee; the reason is only a recorded label |
| Mechanism | A **`Calendar::Schedule`** owned by the provider — single-day terminating RRULE (`occurrence: once`), `status: active`, `title` = the reason. NOT a `Calendar::Event`. |
| Availability | Driven by the **existing** `Profile.available_on` machinery — **no change to `available_on`** (see "Why no `available_on` change") |
| Enforcement | Block **new** assignment only (existing queue entries untouched), at three gates: `ListAvailableProviders`, `QueueCustomer`, `transfer_customer` |
| Guarantee | Unavailable providers are **skipped** in `Commerce::GuaranteeReconciliation` (rostered via working hours, but excluded by `unavailable_on?`) |
| Confirmation | Confirmation-gated **write** tool (`trusted? = false`), consistent with `mark_provider_late` |
| Category | Reuse the existing `:attendance_ops` category — no new category |
| Agent prompts | Update **DispatchAgent** + **ActorAgent** instructions for **both** `mark_provider_late` and `mark_provider_unavailable` |

## Why no `available_on` change

`Profile.available_on` (`app/models/concerns/working_hour_schedule/schedule_availability.rb`) excludes providers whose schedules match:

```ruby
record_schedules.status_upcoming.where(starts_at: start_date..)
  .or(record_schedules.where(ends_at: ..end_date))
```

i.e. `(status_upcoming AND starts_at >= start_date) OR (ends_at <= end_date)`. The **second disjunct has no status filter**. A "today, once" schedule has `ends_at` set to the occurrence (today) by `Calendar::Schedule#set_date_range`, so `ends_at <= end_date` matches it **regardless of status**. Therefore an `active` once-schedule for today is already excluded by `available_on`. No modification needed.

**Status caveat (documented, not a bug):** `Calendar::Schedule`'s `before_save :set_status` only ever assigns `:upcoming` (future occurrence) or `:occured` (no future occurrence); it leaves an explicitly-set `:active` untouched only when the next occurrence resolves to *today*. Depending on the occurrence time vs. `Time.zone.now`, today's schedule may normalize to `:occured`. This does **not** affect correctness: both the availability exclusion (`ends_at <= end_date` branch) and the absence predicate (below) are **status-agnostic** — they key off `ends_at`/`starts_at` dates, not status. We still pass `status: :active` to honor the intended semantics.

---

## Component 1 — `Calendar::Schedule` absence builder

```ruby
# Calendar::Schedule
ABSENCE_TITLES = {
  absent: "Absent",
  sick: "Sick",
  emergency_leave: "Emergency Leave"
}.freeze

# Records an all-day, single-occurrence (once) absence schedule for the provider.
# Idempotent per owner + title + date. Returns the schedule.
def self.mark_unavailable!(provider:, reason:, date: Date.current)
  title = ABSENCE_TITLES.fetch(reason.to_sym) # raises KeyError on unknown reason
  start = date.in_time_zone.beginning_of_day
  ical  = IceCube::Schedule.new(start) { |s| s.add_recurrence_rule(IceCube::Rule.daily.count(1)) }.to_ical

  schedule = provider.schedules.where(title: title).where(starts_at: date.all_day).first ||
             provider.schedules.build
  schedule.assign_attributes(title: title, rrule: ical, status: :active)
  schedule.save!
  schedule
end
```

- `IceCube::Rule.daily.count(1)` ⇒ a terminating RRULE ⇒ `set_occurrence` resolves `occurrence: :once`; `set_date_range` sets `starts_at`/`ends_at` to the single occurrence (the date).
- `ABSENCE_TITLES.fetch` raises `KeyError` on an unknown reason — the tool validates the reason before calling, so this is a defensive guard.
- Idempotency: re-marking the same provider+reason+date updates the existing schedule rather than duplicating.

## Component 2 — `Provider::Profile#unavailable_on?`

```ruby
def unavailable_on?(date)
  schedules.where(title: Calendar::Schedule::ABSENCE_TITLES.values)
           .where(starts_at: date.all_day)
           .exists?
end
```

Date-based and status-agnostic (robust to the `set_status` normalization). Used by the guarantee and the targeted enforcement gates.

## Component 3 — The tool (`Assistant::Tools::MarkProviderUnavailable`)

```ruby
module Assistant
  module Tools
    class MarkProviderUnavailable < Base
      description "Mark a provider unavailable for a day (absent, sick, or emergency leave). " \
                  "They will not receive customers that day and forfeit the daily commission guarantee."
      param :query,  type: :string, required: true,  desc: "provider name fragment or code"
      param :reason, type: :string, required: true,  desc: "one of: absent, sick, emergency_leave"
      param :date,   type: :string, required: false, desc: "ISO date (YYYY-MM-DD); defaults to today"

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = false

      def execute(query:, reason:, date: nil)
        reason_key = reason.to_s.downcase.to_sym
        return {error: "invalid_reason", allowed: Calendar::Schedule::ABSENCE_TITLES.keys.map(&:to_s)} \
          unless Calendar::Schedule::ABSENCE_TITLES.key?(reason_key)

        provider = Provider::Profile.hybrid_search(query, match: "name", limit: 1).first
        return {error: "no_matches"} if provider.nil?

        on = date.present? ? Date.parse(date) : Date.current
        Calendar::Schedule.mark_unavailable!(provider: provider, reason: reason_key, date: on)

        {
          provider: provider.code,
          reason: reason_key.to_s,
          date: on.iso8601,
          summary: "Marked #{provider.full_name} (#{provider.code}) #{Calendar::Schedule::ABSENCE_TITLES[reason_key]} on #{on.iso8601}"
        }
      rescue Date::Error
        {error: "invalid_date", message: "Could not parse date '#{date}'"}
      rescue ActiveRecord::RecordInvalid => e
        {error: "invalid", message: e.message}
      end
    end
  end
end
```

Mirrors `MarkProviderLate`: `hybrid_search` lookup, `no_matches`/`invalid_date`/`invalid` error hashes, plus `invalid_reason`.

## Component 4 — Availability enforcement (block new assignment only)

- **`ListAvailableProviders`** — intersect with `Profile.available_on` (full availability: working hours + schedules, auto-excluding absences) before excluding in-session providers:
  ```ruby
  available = Provider::Profile.available_on(datetime: Time.zone.now.all_day)
  busy_ids  = Calendar::Event.status_in_session.where(owner_type: "Provider::Profile").pluck(:owner_id)
  records   = available.where.not(id: busy_ids).order(:id).limit(5)
  ```
  (This also gives the tool working-hours awareness it previously lacked — an accepted broadening.)
- **`QueueCustomer`** — after resolving `owner`, when it is a `Provider::Profile` that is `unavailable_on?(Date.current)`, return `{error: "provider_unavailable", reason: <title>}`. The generic/Organization queue is unaffected (guard only when the owner is a provider).
- **`transfer_customer`** — when the **target** provider is `unavailable_on?(Date.current)`, return `{error: "provider_unavailable", ...}` before moving the customer.
- Customers already queued under a provider before they were marked unavailable are **left as-is** (handled manually).

## Component 5 — Guarantee interaction (`Commerce::GuaranteeReconciliation`)

Add to `reconcile(provider)`, alongside the existing `late_on?` skip:

```ruby
return if provider.late_on?(date)
return if provider.unavailable_on?(date)
```

No roster-derivation change is needed: the absence is a `Calendar::Schedule`, not a `Calendar::Event`, so it never appears in `scheduled_provider_ids`. The provider stays rostered via their working hours and is excluded purely by the predicate.

## Component 6 — Classifier wiring (no new category)

- `ToolRegistry`: add `mark_provider_unavailable` to `CATEGORY_TOOLS[:attendance_ops]`, `CATEGORY_TOOLS[:multi]`, and `TOOL_CLASSES`.
- `CategoryClassifier` SYSTEM_PROMPT: broaden the `:attendance_ops` bullet to cover absent/sick/emergency-leave phrasings.
- `CategoryCentroids`: add unavailable-phrasing examples to the existing `attendance_ops` array, e.g.:
  - "mark Jane absent today", "Pedro is sick today", "Maria on emergency leave",
    "John can't come in today", "mark provider unavailable", "Alice called in sick"
- No `CentroidClassifier::INTENT_CATEGORIES` change (`:attendance_ops` already present).

## Component 7 — Agent prompt updates

### DispatchAgent (`app/domains/assistant/services/dispatch_agent.rb`)
- Add `mark_provider_late` and `mark_provider_unavailable` to the **write-tool** enumerations (the tool-type lists at the top of the prompt, the "## What requires confirmation" section, and the status-meaning notes) — both are confirmation-gated writes.
- Add an **"## Attendance marking"** section:
  - `mark_provider_late` — flags a provider tardy for a day; affects their daily commission guarantee. Write ⇒ two-turn confirmation.
  - `mark_provider_unavailable` — marks a provider `absent` / `sick` / `emergency_leave` for a day; they will not receive customers and forfeit the guarantee. Write ⇒ two-turn confirmation. Requires a `reason`.
  - Flow: resolve the provider via `find_provider` → emit `confirmation` ("...Confirm? (yes/no)") → on affirmative, `done` with `tool_names: ["mark_provider_unavailable"]` (or `mark_provider_late`) and a complete prompt.
- Add one worked example ("mark Jane absent today" → confirmation turn → done turn with the reason).

### ActorAgent (`app/domains/assistant/services/actor_agent.rb`)
- Add **Procedures** for both tools:
  - `mark_provider_late` — call `mark_provider_late(query, date?)`; success → narrate who was marked late and the date; errors (`no_matches`, `invalid_date`, `invalid`) → narrate and stop.
  - `mark_provider_unavailable` — call `mark_provider_unavailable(query, reason, date?)`; success → narrate provider, reason, date; errors (`no_matches`, `invalid_reason`, `invalid_date`, `invalid`) → narrate and stop.

---

## Data flow

```
Manager (chat): "mark Jane sick today"
  → CategoryClassifier → :attendance_ops
  → DispatchAgent: find_provider("Jane") → status "confirmation"
       "I'll mark Jane (P-ABC) as Sick today — she won't take customers and won't get the
        daily guarantee. Confirm? (yes/no)"
  → Manager: "yes"
  → DispatchAgent: status "done", tool_names ["mark_provider_unavailable"]
  → ActorAgent: mark_provider_unavailable(query:"Jane", reason:"sick")
       → Calendar::Schedule.mark_unavailable!(provider: Jane, reason: :sick, date: today)
       → narrate

Effect for the rest of the day:
  - ListAvailableProviders → Jane excluded (Profile.available_on drops her)
  - QueueCustomer(provider: Jane) → {error: "provider_unavailable", reason: "Sick"}
  - transfer_customer(to: Jane) → {error: "provider_unavailable", ...}
  - GuaranteeReconciliation → Jane skipped (unavailable_on? true) → no ₱500 top-up
```

## Out of scope (YAGNI)

- No auto-reassignment/cancellation of customers already queued under a now-unavailable provider.
- No half-day or time-ranged unavailability (whole-day only).
- No new classifier category; no change to `mark_provider_late` behavior.
- No change to `Profile.available_on`.
- No reason stored as a separate column (it lives in `Calendar::Schedule#title`).

## Testing approach

- **`Calendar::Schedule.mark_unavailable!`** — creates a once-schedule for the provider with the reason title and the date; idempotent per provider+reason+date; raises on an unknown reason.
- **`Provider#unavailable_on?`** — false with no absence; true after `mark_unavailable!`; scoped to the date and to absence titles.
- **`Profile.available_on`** — a provider with a today absence schedule is excluded (regression-style assertion proving the existing machinery catches it).
- **`Assistant::Tools::MarkProviderUnavailable`** — write predicates; marks absent/sick/emergency for today and explicit date; `invalid_reason`, `no_matches`, `invalid_date` branches; resulting `unavailable_on?` true.
- **Enforcement** — `ListAvailableProviders` omits an unavailable provider; `QueueCustomer` and `transfer_customer` return `provider_unavailable` for an unavailable target; existing queue entries untouched.
- **`Commerce::GuaranteeReconciliation`** — an unavailable, otherwise-rostered, on-time provider gets **no** guarantee top-up.
- **Wiring** — `ToolRegistry` maps/contains `mark_provider_unavailable` (attendance_ops + multi); gate-open exposes it, gate-closed does not; full `spec/domains/assistant` suite green (update any count/category assertions).

Follow project RSpec conventions (real records, factory traits, multi-tenant via ros-apartment).
