# Daily Cashier Auto-Close — Design

**Date:** 2026-07-26
**Status:** Approved (pending spec review)

## Problem

Cash-register sessions (`Commerce::Cashier`) are opened by staff at check-in and are
meant to be closed by staff at check-out, where a human counts the physical drawer
cash and records it as `closing_cash_cents`. When staff forget to check out, cashiers
stay `open` indefinitely — leaking across days, blocking a fresh check-in (only one
open cashier per account is allowed), and leaving end-of-day guarantee reconciliation
un-triggered.

We need a cron job that closes any open cashier every single day, at each
organization's local end-of-day.

## Non-goals

- No attempt to reconstruct or fabricate a physical cash count.
- No change to the human check-in / check-out flow.
- No new UI (a follow-up may surface `auto_closed` in reports; out of scope here).

## Decisions (from brainstorming)

- **Which cashiers:** close **all** open cashiers (not just stale ones).
- **Closing cash:** do **not** fabricate a count. Leave `closing_cash` as `nil` and
  mark the session as system-closed via a new `auto_closed` boolean.

## Approach

Mirror the existing `Commerce::DailyGuaranteeSweepJob` pattern: an hourly GoodJob
cron that iterates every `Organization`, `switch`es into its tenant schema, and acts
in the org's local timezone — so each org closes at its own midnight rather than a
single fixed UTC hour.

### Schema change

Migration on `commerce_cashiers`:

- Add `auto_closed` boolean, `null: false, default: false`.
- Make `closing_cash_cents` nullable: `change_column_null :commerce_cashiers,
  :closing_cash_cents, true`. (Existing rows keep their `0`; the default stays `0`
  for the human check-out path.)

Model (`Commerce::Cashier`):

- `monetize :closing_cash_cents, allow_nil: true` so a `nil` cents column yields a
  `nil` Money rather than raising.

### Service — `Commerce::CashierCheckout`

Add an optional `auto:` keyword (default `false`). Current signature:

```ruby
def call(cashier:, closing_cash_cents: nil, auto: false)
```

- **Human path** (`auto: false`, unchanged): records the counted `closing_cash`,
  snapshots totals, sets `closed_at`, transitions to `closed`.
- **Auto path** (`auto: true`): sets `state: :closed`, `closed_at: Time.current`,
  `auto_closed: true`, `closing_cash: nil`, and still snapshots
  `orders_total_cents` / `invoices_total_cents` from the live associations.

### Job — `Commerce::CashierAutoCloseJob`

```ruby
module Commerce
  class CashierAutoCloseJob < ApplicationJob
    def perform
      Organization.find_each do |organization|
        organization.switch do
          Time.use_zone(organization.timezone) do
            next unless Time.current.hour == 0 # org-local midnight

            Commerce::Cashier.open.find_each do |cashier|
              Commerce::CashierCheckout.call(cashier:, auto: true)
            end
          end
        end
      rescue => e
        Rails.logger.error("[CashierAutoClose] org=#{organization.id} #{e.class}: #{e.message}")
      end
    end
  end
end
```

- Runs hourly; the `hour == 0` gate fires the actual close once per org-local day.
- Per-org `rescue` so one tenant's failure does not abort the sweep.

### Cron registration

Add to `config.good_job.cron` in `config/initializers/good_job.rb`:

```ruby
cashier_auto_close: {
  class: "Commerce::CashierAutoCloseJob",
  cron: "0 * * * *",
  queue: "cron"
}
```

### Reconciliation interaction

`Commerce::Cashier#after_update` already enqueues `GuaranteeReconciliationJob` when
the **last** open cashier is closed. Auto-closing all open cashiers therefore
triggers reconciliation exactly once (on the final close), matching the manual
end-of-day behavior. No change needed.

## Testing (TDD)

1. **`CashierCheckout` auto-path spec** — `auto: true` sets `auto_closed: true`,
   `closing_cash` nil, `state` closed, `closed_at` present, and snapshots
   `orders_total_cents` / `invoices_total_cents`. Human path unchanged.
2. **`CashierAutoCloseJob` spec** — closes all open cashiers only when org-local
   hour is 0 (freeze time at 00:xx vs a non-midnight hour); no-op when none open;
   iterates tenants via `switch`; a raising tenant is logged and does not stop others.
3. **`Cashier` model spec** — `auto_closed` defaults to `false`; `closing_cash`
   accepts `nil` (allow_nil monetize).

## Files touched

- `db/migrate/<ts>_add_auto_closed_to_commerce_cashiers.rb` (new)
- `db/schema.rb` (regenerated)
- `app/domains/commerce/models/cashier.rb`
- `app/domains/commerce/services/cashier_checkout.rb`
- `app/domains/commerce/jobs/cashier_auto_close_job.rb` (new)
- `config/initializers/good_job.rb`
- `app/domains/commerce/ARCHITECTURE.md` (document the auto-close path)
- Specs for each of the above.
