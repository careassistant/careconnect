# Provider Daily Commission Guarantee — Design

**Date:** 2026-05-30
**Domain:** `app/domains/commerce` (with touchpoints in `provider`, `calendar`, `assistant`)
**Status:** Approved for planning

## Business rules

1. Each attendant (`Provider::Profile`) earns **40% commission** on each service rendered to a customer.
2. If, at the end of a day, a provider's **total commission earnings** fall below a per-provider minimum (**default ₱500**), they are **topped up to that minimum**.
3. The daily minimum applies **only to providers who came on time**. By default every provider is assumed on time; managers explicitly flag a provider as **late**, which disqualifies that day's top-up.

## Decisions

| Aspect | Decision |
|---|---|
| 40% rate | **Configuration only** — set `commission_rate = 40` on each `Catalog::Service`. The existing per-item commission engine is unchanged. |
| Floor basis | The day's **commission earnings only** (`commission_amount`), which already excludes tips. Tips continue to pass through untouched. |
| Top-up shape | A separate **guarantee `Commerce::Commission`** (`direction: :debit`, `guarantee: true`). |
| Day attribution | Commission `created_at` date. |
| Eligible roster | Providers **scheduled/rostered** that day (a `Calendar::WorkingHour` for the weekday **or** a non-cancelled `Calendar::Event` on the date), even with zero orders. |
| Minimum value | **Per-provider** monetized column on `provider_profiles`, default `500_00` PHP. |
| Punctuality | Default on time. A **late marker = all-day `Calendar::Event`** owned by the provider, created with the `:create_overlapping_event` validation context. |
| Late-flag entry point | **AI agent tool only** — a new write tool in the Assistant v3 dispatch/actor pipeline. No REST endpoint. |
| Reconciliation trigger | **On cashier close, gated on the last open cashier** (organization-wide) **+ a nightly cron safety net.** The reconciler is idempotent and recomputes. |
| Invoice topology | An **org-billed inbound source invoice** (`recipient = Organization`) anchors the guarantee commissions; payout to the provider reuses the existing `dispatch_outbound` flow. |

---

## Component 1 — The 40% rate (configuration, no code)

The existing engine in `Commerce::Commission.accumulate_item_amounts` already computes
`item.amount * (catalog_item.commission_rate + provider.commission_modifier).clamp(0,100) / 100`,
capped at `catalog_item.max_commission_amount`. The 40% rule is achieved by **data**, not code:

- Set `commission_rate = 40` on the relevant `Catalog::Service` records.

**Two configuration constraints to honor** (no code change, but must be set correctly, or 40% is silently clipped):

- `Catalog::Service#max_commission_rate` must be **≥ 40** — otherwise `max_commission_amount = price * max_commission_rate/100` caps the commission below 40%.
- `Provider::Profile#commission_modifier` (validated `0..40`) is **added on top** of the catalog rate. For a clean flat 40%, the modifier should be **0**.

No migration and no engine change for this component.

---

## Component 2 — Per-provider daily minimum

Add a monetized column to `provider_profiles`:

| Column | Type | Notes |
|---|---|---|
| `daily_guarantee_minimum_cents` | integer | `default: 500_00`, `null: false` |
| `daily_guarantee_minimum_currency` | string | `default: "PHP"`, `null: false` |

```ruby
# Provider::Profile
monetize :daily_guarantee_minimum_cents
```

The reconciler reads `provider.daily_guarantee_minimum` per provider. No global constant.

---

## Component 3 — Late marker (`Calendar::Event`)

Lateness is recorded as an all-day `Calendar::Event` owned by the provider. The
`:create_overlapping_event` validation context (already supported by the model)
bypasses `verify_schedule_availability` and `verify_booked_slot_availability`, so
the marker never conflicts with the provider's working hours or queue.

```ruby
# Calendar::Event
LATE_MARKER_TITLE = "Late"

scope :late_markers, -> { where(title: LATE_MARKER_TITLE) }

def self.mark_late!(provider:, date: Date.current)
  day = date.in_time_zone               # org/tenant zone
  find_or_initialize_by(
    owner: provider,
    title: LATE_MARKER_TITLE,
    list_date: date
  ).tap do |event|
    event.starts_at ||= day.beginning_of_day
    event.ends_at   ||= day.end_of_day
    event.save!(context: :create_overlapping_event)
  end
end
```

Helper on the provider side (or a query in the reconciler):

```ruby
# Provider::Profile
def late_on?(date)
  Calendar::Event.late_markers.where(owner: self, list_date: date).exists?
end
```

**Identification is by the frozen `LATE_MARKER_TITLE` constant** — `Calendar::Event`
has no `kind`/`category` column, and adding one is out of scope (YAGNI). The roster
query (Component 5) must **exclude late-marker events** so a provider whose only event
that day is their own late marker isn't counted as "rostered" through it.

---

## Component 4 — Late-flagging AI agent tool

Flagging is exposed **only** through the Assistant v3 dispatch/actor pipeline
(`app/domains/assistant/ARCHITECTURE.md`). It is a **write** tool, subject to the
standard confirmation safety invariant (prior dispatch turn `confirmation` + affirmative reply).

New tool: `Assistant::Tools::MarkProviderLate` (a `RubyLLM::Tool` subclass).

- **Params:** provider identifier (code or name) and an optional `date` (default today).
- **Behavior:** resolves the `Provider::Profile`, calls `Calendar::Event.mark_late!(provider:, date:)`, narrates the result.

Wiring touchpoints in the Assistant domain:

- Register the class in `Assistant::ToolRegistry::TOOL_CLASSES`.
- Add a new category **`:attendance_ops`** with `find_provider` (read) + `mark_provider_late` (write); add it to the `:multi` superset.
- Extend the classifier: add `:attendance_ops` to the `CategoryClassifier`/Mistral structured-output enum and seed `Assistant::CategoryCentroids` with example phrases (e.g. "mark Jane late today", "Pedro came in late", "flag provider P-ABC as tardy").

> Rationale for a dedicated category: attendance is a genuinely new operational area;
> folding it into `:session_ops` would blur the centroid corpus. The category is small
> (one read + one write tool).

---

## Component 5 — Reconciliation

### Service object

`Commerce::GuaranteeReconciliation` (PORO), run **inside the tenant** for a given `date`:

1. **Resolve the roster** — providers with a `Calendar::WorkingHour` for that weekday
   **or** a non-cancelled `Calendar::Event` on `date` (`status != :cancelled`),
   **excluding** `Calendar::Event.late_markers`.
2. For each rostered provider:
   - **Skip if late** — `provider.late_on?(date)`.
   - **Sum earnings** — sum `commission_amount_cents` of the provider's commissions where
     `direction: :debit`, `guarantee: false`, and `created_at::date == date`.
     (Tips are excluded automatically — `commission_amount` never includes `tip_amount`.)
   - **Compute shortfall** — `shortfall = provider.daily_guarantee_minimum - earnings`;
     skip if `shortfall <= 0`.
   - **Upsert the guarantee commission** (idempotent):
     - If no guarantee commission exists for that provider + `date` → create one.
     - If an **unpaid** guarantee commission exists → update its `commission_amount` to the
       current `shortfall` (handles re-runs / earlier partial close).
     - Never modify a guarantee commission that already has payouts (`paid_amount > 0`).

### Guarantee commission attributes

```ruby
Commerce::Commission.create!(
  recipient:         provider,
  invoice:           guarantee_source_invoice,   # see Component 6
  direction:         :debit,
  guarantee:         true,
  base_amount:       Money.new(0, "PHP"),
  commission_rate:   0,
  commission_amount: shortfall,
  tip_amount:        Money.new(0, "PHP"),
  status:            :pending
)
```

### Triggers

**A. Cashier close (primary), gated on last open cashier (organization-wide).**

When a `Commerce::Cashier` transitions to `closed`, enqueue reconciliation **only if no
other cashier remains `open`** in the organization:

```ruby
# Commerce::Cashier
after_update_commit :reconcile_guarantees_if_day_closed

def reconcile_guarantees_if_day_closed
  return unless saved_change_to_state? && closed?
  return if Commerce::Cashier.open.where.not(id: id).exists?  # org-wide

  Commerce::GuaranteeReconciliationJob.perform_later(date: Date.current)
end
```

`Commerce::GuaranteeReconciliationJob` (GoodJob) calls the service. Running heavy work
off the request via a job, consistent with the domain's existing job usage.

**B. Nightly cron safety net.**

A per-tenant recurring GoodJob entry (`config/recurring.yml`) reconciles the just-ended
day for organizations whose day was never closed. It iterates organizations, switches into
each tenant, and runs `Commerce::GuaranteeReconciliation` for "yesterday" in that org's
timezone. Because the service is idempotent, overlap with a close-triggered run is harmless.

---

## Component 6 — Invoice topology & payout

### Org-billed source invoice

A `Commerce::Commission` requires a source `invoice` (`invoice_id` stays `NOT NULL`). A
guarantee has no customer sale behind it, so the reconciler **finds or creates one inbound
invoice per organization per day** that anchors all that day's guarantee commissions:

```ruby
Commerce::Invoice.find_or_create_by!(
  direction: :inbound,
  recipient: current_organization,     # resolved from the active tenant
  reference: "GUARANTEE-#{date.iso8601}"
) do |inv|
  inv.status = :issued                 # not paid — the org does not "pay itself"
end
```

- `recipient = Organization` records the business booking the guarantee expense.
- A single summarizing `Commerce::InvoiceItem` (`kind: :commission`) describes the batch
  total ("Daily guarantee top-up — <date>"); `subtotal`/`total` set accordingly.
- Left in `issued` (not `paid`) so it never triggers `on_paid → generate_commissions!`.
  (Even if it did, `orders_for` returns none for this invoice → harmless no-op.)

### Schema change

Add to `commerce_commissions`:

| Column | Type | Notes |
|---|---|---|
| `guarantee` | boolean | `default: false`, `null: false`, indexed |

Distinguishes top-ups from normal commissions and excludes them from the daily aggregate
(avoiding double-counting on re-runs).

### Payout (no new code)

Guarantee commissions are created `:pending` and flow through the **existing** payout
machinery unchanged — they are swept into the provider's outbound payout invoice via
`Commerce::Commission.issue_invoice(commissions).dispatch_outbound` + `CommissionPayout`,
exactly like normal commissions. Reconciliation does **not** trigger payout.

---

## End-to-end data flow

```
Manager (chat): "mark Jane late today"
   └─ Assistant dispatch/actor → Tools::MarkProviderLate
        └─ Calendar::Event.mark_late!(provider: Jane, date: today)   # all-day "Late" event

... normal day: orders completed → invoices paid → debit Commissions created (40% per service) ...

Last cashier closes for the org (or nightly cron fires)
   └─ Commerce::GuaranteeReconciliationJob.perform_later(date: today)
        └─ Commerce::GuaranteeReconciliation.call(date: today)
             ├─ roster = rostered providers (working hours or non-cancelled events, minus late markers)
             ├─ for each provider:
             │    skip if late_on?(today)
             │    earnings = Σ commission_amount (debit, non-guarantee, created today)
             │    shortfall = provider.daily_guarantee_minimum - earnings
             │    next if shortfall <= 0
             │    upsert guarantee Commission(amount: shortfall) → org-billed source invoice
             └─ (Jane is skipped — she was flagged late)

Later: manager pays out provider
   └─ Commission.issue_invoice(provider's pending commissions).dispatch_outbound  # existing flow, includes guarantee
```

---

## Edge cases & idempotency

- **On-time, zero orders, rostered** → earnings 0 < minimum → topped up to the full minimum. (Intended.)
- **Late, any earnings** → no guarantee that day (skipped entirely).
- **Earnings ≥ minimum** → no guarantee.
- **Multiple registers / re-close** → last-open-cashier gate defers reconciliation to the
  final close; the idempotent upsert corrects any earlier partial value (provided the
  guarantee isn't already paid out).
- **No close all day** → nightly cron covers it.
- **Already-paid guarantee** → never mutated; treated as final.
- **Tips** → never counted toward the floor and never altered.
- **Refund/credit commissions** (`direction: :credit`) → excluded from the earnings sum
  (sum is restricted to `:debit`, `guarantee: false`).

---

## Out of scope (YAGNI)

- No clock-in/check-in UI or attendance dashboard — lateness is the single all-day event.
- No REST endpoint for flagging late — agent tool only.
- No changes to the per-item commission calculation engine.
- No `kind`/`category` column on `Calendar::Event` — title-constant identification.
- No configurable org-level minimum — per-provider column only.

---

## Testing approach

- **`Calendar::Event.mark_late!`** — creates an all-day event with the marker title under
  `:create_overlapping_event`; idempotent for the same provider/date; `late_on?` reflects it.
- **`Commerce::GuaranteeReconciliation`** — roster derivation (working hours vs events,
  late markers excluded); skip-when-late; top-up amount = shortfall; no top-up when
  earnings ≥ minimum; zero-order rostered on-time provider topped up; tips excluded;
  credit commissions excluded; idempotent upsert across re-runs; unpaid-only mutation.
- **Cashier close trigger** — reconciliation enqueued only when no other cashier is open
  org-wide; not enqueued while another is open.
- **Nightly cron** — reconciles a day with no close; harmless when a close already ran.
- **`Assistant::Tools::MarkProviderLate`** — resolves provider, creates the marker, respects
  the write confirmation gate; classifier routes "mark X late" phrasing to `:attendance_ops`.
- **Org-billed source invoice** — created `issued` with `recipient = Organization`;
  guarantee commissions anchor to it; payout via existing `dispatch_outbound` includes them.

Follow project RSpec conventions (real data over mocks, factory traits, multi-tenant via
ros-apartment). Add a `:guarantee` trait to the commission factory and a `:late` event factory trait.
```