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
| Mechanism | A **`Calendar::Schedule`** owned by the provider — single-day terminating RRULE (`occurrence: once`) **anchored at end-of-day**, `status: active`, `title` = the reason. NOT a `Calendar::Event`. |
| Availability | Driven by `Profile.available_on`, which **requires a fix** (status-gate both date branches) + a **nightly schedule-expiry cron** to be correct (see "available_on fix") |
| Tech debt | Adds the schedule status→`occured` cron the `Calendar::Schedule` TODO calls for (`schedule.rb:7`); also **required** for availability correctness |
| Enforcement | Block **new** assignment only (existing queue entries untouched), at three gates: `ListAvailableProviders`, `QueueCustomer`, `transfer_customer` |
| Guarantee | Unavailable providers are **skipped** in `Commerce::GuaranteeReconciliation` (rostered via working hours, but excluded by `unavailable_on?`) |
| Confirmation | Confirmation-gated **write** tool (`trusted? = false`), consistent with `mark_provider_late` |
| Category | Reuse the existing `:attendance_ops` category — no new category |
| Agent prompts | Update **DispatchAgent** + **ActorAgent** instructions for **both** `mark_provider_late` and `mark_provider_unavailable` |

## `available_on` fix (required)

`Profile.available_on` (`app/models/concerns/working_hour_schedule/schedule_availability.rb`) currently excludes providers whose schedules match:

```ruby
record_schedules.status_upcoming.where(starts_at: start_date..)
  .or(record_schedules.where(ends_at: ..end_date))
```

i.e. `(status_upcoming AND starts_at >= start_date) OR (ends_at <= end_date)`. The **second disjunct has no lower bound and no status filter**, so **any** schedule whose `ends_at` is on-or-before the queried day matches — including schedules that ended weeks ago. Since this feature is the first real producer of schedules, a single past absence would permanently exclude a provider from availability on **all future days**.

**Verified empirically** (test tenant): a provider with an absence schedule dated *last week* is reported `available_on(today) = false`, and flipping that schedule's status to `occured` does **not** fix it (the branch ignores status).

**The fix** — status-gate **both** branches on `status ∈ {upcoming, active}`:

```ruby
blocking = record_schedules.where(status: %i[upcoming active]) # add a Calendar::Schedule.blocking scope
upcoming_schedules = blocking.where(starts_at: start_date..)
  .or(blocking.where(ends_at: ..end_date))
```

Now a schedule only blocks while it is `upcoming` or `active`. Paired with the nightly cron (Component 8) that flips past schedules to `occured`, past absences stop blocking. **Both pieces are required** — without the cron, yesterday's still-`active` absence (anchored at end-of-day, `ends_at` ≤ today) would keep matching the second branch and block today.

**Verified empirically** with the fix applied: today's `active` absence ⇒ `available_on(today) = false` (blocked, correct); a past absence with status `occured` ⇒ `available_on(today) = true` (not blocked, correct); no schedule ⇒ `true`.

**End-of-day anchor (critical):** `Calendar::Schedule#set_status` (a `before_save`) sets `:occured` when there is no occurrence after `Time.zone.now`. A once-schedule anchored at `beginning_of_day` is therefore flipped to `:occured` the moment it is saved later in the day — which, under the status-gated query, would make it stop blocking (provider wrongly available). Anchoring the single occurrence at **`date.end_of_day`** keeps `next_occurrence(now)` on the target day, so the explicitly-set `status: :active` survives and the schedule blocks for the whole day. (Verified empirically: end-of-day anchor persists as `active`; beginning-of-day persists as `occured`.) The absence predicate stays **date-based** (status-agnostic) so it is unaffected by status normalization.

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
  title  = ABSENCE_TITLES.fetch(reason.to_sym) # raises KeyError on unknown reason
  anchor = date.in_time_zone.end_of_day        # end-of-day so set_status keeps it :active for the day
  ical   = IceCube::Schedule.new(anchor) { |s| s.add_recurrence_rule(IceCube::Rule.daily.count(1)) }.to_ical

  schedule = provider.schedules.where(title: title).where(starts_at: date.all_day).first ||
             provider.schedules.build
  schedule.assign_attributes(title: title, rrule: ical, status: :active)
  schedule.save!
  schedule
end
```

- `IceCube::Rule.daily.count(1)` ⇒ a terminating RRULE ⇒ `set_occurrence` resolves `occurrence: :once`; `set_date_range` sets `starts_at`/`ends_at` to the single occurrence (the date's end-of-day).
- **End-of-day anchor is load-bearing** (see "available_on fix"): a beginning-of-day occurrence is flipped to `:occured` by `set_status` immediately, which would defeat the status-gated availability query.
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

## Component 8 — `Profile.available_on` fix + `Calendar::Schedule.blocking` scope

- Add `scope :blocking, -> { where(status: %i[upcoming active]) }` to `Calendar::Schedule`.
- In `ScheduleAvailability#available_on`, replace the `upcoming_schedules` query so **both** branches use `blocking` (status-gated), as shown in "available_on fix". This is the central correctness change; it is exercised by a regression test (past-absence-does-not-block) plus the today-absence-blocks test.

## Component 9 — Schedule status-expiry cron (`Calendar::ExpireSchedulesJob`)

Addresses the `Calendar::Schedule` TODO (`schedule.rb:7`) and is **required** for the availability fix to hold over time (flips a past day's still-`active`/`upcoming` absence to `occured` so it stops blocking).

```ruby
module Calendar
  # Nightly: terminating (once) schedules whose occurrence has passed are no
  # longer blocking — flip upcoming/active → occured. Recurring schedules have
  # ends_at = nil and are skipped. Runs per tenant.
  class ExpireSchedulesJob < ApplicationJob
    def perform
      Organization.find_each do |organization|
        organization.switch do
          Calendar::Schedule
            .where(status: %i[upcoming active])
            .where.not(ends_at: nil)
            .where(ends_at: ...Time.current) # ends_at < now (absolute time; timezone-safe)
            .update_all(status: Calendar::Schedule.statuses[:occured], updated_at: Time.current)
        rescue => e
          Rails.logger.error("[ExpireSchedules] org=#{organization.id} #{e.class}: #{e.message}")
        end
      end
    end
  end
end
```

- `update_all` is intentional (bulk, callback-free; we are deliberately setting the terminal status).
- `where.not(ends_at: nil)` skips recurring schedules (which never expire).
- Absolute-time comparison (`ends_at < Time.current`) is timezone-safe — an absence anchored at the org-local end-of-day only expires after that instant passes, so it stays `active` for its whole local day.
- Remove the `# TODO: needs a cron…` comment in `schedule.rb` once this lands.
- `config/recurring.yml`: schedule nightly, e.g. `schedule: "0 1 * * *"` (after midnight so the prior day's end-of-day occurrences are in the past).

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
- No reason stored as a separate column (it lives in `Calendar::Schedule#title`).
- The `available_on` fix is scoped to status-gating the two existing branches — no broader rework of the availability algorithm.

## Testing approach

- **`Calendar::Schedule.mark_unavailable!`** — creates a once-schedule for the provider with the reason title and the date; idempotent per provider+reason+date; raises on an unknown reason.
- **`Provider#unavailable_on?`** — false with no absence; true after `mark_unavailable!`; scoped to the date and to absence titles.
- **`Profile.available_on` (Component 8 fix)** — a provider with a **today** absence (active, end-of-day anchor) is excluded; a provider whose only absence is **past** and `occured` is **NOT** excluded (the regression that proves the status-gating fix); no-schedule provider is available. `Calendar::Schedule.blocking` returns only upcoming/active.
- **`Calendar::ExpireSchedulesJob`** — flips a past `active`/`upcoming` terminating schedule to `occured`; leaves a future schedule and recurring (`ends_at: nil`) schedules untouched; per-org isolation (one raising org doesn't abort the sweep).
- **`Assistant::Tools::MarkProviderUnavailable`** — write predicates; marks absent/sick/emergency for today and explicit date; `invalid_reason`, `no_matches`, `invalid_date` branches; resulting `unavailable_on?` true.
- **Enforcement** — `ListAvailableProviders` omits an unavailable provider; `QueueCustomer` and `transfer_customer` return `provider_unavailable` for an unavailable target; existing queue entries untouched.
- **`Commerce::GuaranteeReconciliation`** — an unavailable, otherwise-rostered, on-time provider gets **no** guarantee top-up.
- **Wiring** — `ToolRegistry` maps/contains `mark_provider_unavailable` (attendance_ops + multi); gate-open exposes it, gate-closed does not; full `spec/domains/assistant` suite green (update any count/category assertions).

Follow project RSpec conventions (real records, factory traits, multi-tenant via ros-apartment).
