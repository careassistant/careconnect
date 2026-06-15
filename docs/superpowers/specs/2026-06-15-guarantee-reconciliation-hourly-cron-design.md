# Guarantee Reconciliation Hourly Cron Design

**Date:** 2026-06-15
**Status:** Approved

## Overview

Convert `DailyGuaranteeSweepJob` from a single fixed-UTC daily cron into an hourly dispatcher that fires `GuaranteeReconciliationJob` per organization when it is 1am in their local timezone. Adds an explicit idempotency guard (`last_reconciled_on`) on `Organization` to prevent double-enqueue.

## Motivation

The current sweep fires at `01:00 UTC` (≈ 09:00 Manila), which only works correctly for organizations in Asia/Manila. Organizations in other timezones get reconciled at the wrong local time. The new design fires at 1am per each organization's configured timezone.

## Changes

### 1. Migration — `last_reconciled_on` on `organizations`

Add a nullable `date` column to the public `organizations` table:

```ruby
add_column :organizations, :last_reconciled_on, :date
```

No backfill needed — `nil` means never reconciled via this path, which is safe.

### 2. `config/recurring.yml`

Change `daily_guarantee_sweep` schedule from once-daily to hourly:

```yaml
daily_guarantee_sweep:
  class: Commerce::DailyGuaranteeSweepJob
  queue: background
  schedule: "0 * * * *"  # every hour — timezone gate is applied inside the job
```

### 3. `DailyGuaranteeSweepJob`

Iterate all organizations. For each, switch to its tenant and timezone, then:
- Skip if current hour ≠ 1
- Skip if `last_reconciled_on` is already today (double-enqueue guard)
- Otherwise enqueue `GuaranteeReconciliationJob`

`last_reconciled_on` is **not** set here — it is set inside `GuaranteeReconciliationJob` after successful execution.

```ruby
def perform
  Organization.find_each do |organization|
    organization.switch do
      Time.use_zone(organization.timezone) do
        today = Time.current.to_date
        next unless Time.current.hour == 1
        next if organization.last_reconciled_on == today

        Commerce::GuaranteeReconciliationJob.perform_later(date: Date.yesterday)
      end
    end
  rescue => e
    Rails.logger.error("[DailyGuaranteeSweep] org=#{organization.id} #{e.class}: #{e.message}")
  end
end
```

### 4. `GuaranteeReconciliationJob`

Wrap reconciliation and guard update in a single transaction. On failure: log, report to Sentry, do **not** re-raise. Since `last_reconciled_on` is not set on rollback, `DailyGuaranteeSweepJob` will naturally re-enqueue on the next hour tick.

```ruby
def perform(date: Time.zone.today)
  ApplicationRecord.transaction do
    Commerce::GuaranteeReconciliation.call(date: date)
    Organization.find_by(tenant_name: Apartment::Tenant.current)
                &.update_columns(last_reconciled_on: date)
  end
rescue => e
  Rails.logger.error("[GuaranteeReconciliation] tenant=#{Apartment::Tenant.current} date=#{date} #{e.class}: #{e.message}")
  Rails.error.report(e)
end
```

## Data Flow

```
[GoodJob cron — every hour]
        │
        ▼
DailyGuaranteeSweepJob#perform
        │
        ├── for each Organization
        │       │
        │       ├── hour == 1 in org timezone? ──── no ──▶ skip
        │       │
        │       ├── last_reconciled_on == today? ── yes ──▶ skip (already enqueued/ran)
        │       │
        │       └── GuaranteeReconciliationJob.perform_later(date: yesterday)
        │
        ▼
GuaranteeReconciliationJob#perform (tenant context restored by Apartment::ActiveJob)
        │
        ├── ApplicationRecord.transaction do
        │       GuaranteeReconciliation.call(date:)
        │       organization.update_columns(last_reconciled_on: date)
        │   end
        │
        └── on failure ──▶ log + Sentry report, no re-raise
                           last_reconciled_on stays nil → sweep re-enqueues next hour
```

## Failure Recovery

| Failure point | Effect | Recovery |
|---|---|---|
| `GuaranteeReconciliation.call` raises | Transaction rolls back; `last_reconciled_on` unset | Sweep re-enqueues next hour tick |
| `update_columns` raises | Transaction rolls back; reconciliation also rolled back | Sweep re-enqueues next hour tick |
| `DailyGuaranteeSweepJob` crashes mid-iteration | Remaining orgs not processed | Next hour tick resumes (unprocessed orgs still have nil/stale `last_reconciled_on`) |
| GoodJob queue backlog causes job to run after 1am window | `GuaranteeReconciliationJob` still runs and sets guard | Safe — guard is date-keyed, not hour-keyed |

## Error Handling

- Per-org errors in `DailyGuaranteeSweepJob` are rescued and logged; one org's failure does not block others
- `GuaranteeReconciliationJob` rescues all errors, logs with tenant/date context, and calls `Rails.error.report(e)` for Sentry
- No re-raise in `GuaranteeReconciliationJob` — GoodJob sees the job as succeeded; retry loop is handled by the sweep

## Testing

| Scenario | Expected |
|---|---|
| Org at hour==1, `last_reconciled_on` nil | `GuaranteeReconciliationJob` enqueued |
| Org at hour==1, `last_reconciled_on == today` | Job not enqueued (guard fires) |
| Org at hour==3 | Job not enqueued (hour gate fires) |
| Error in one org's sweep block | Other orgs still processed |
| `GuaranteeReconciliation.call` raises in job | Transaction rolled back, `last_reconciled_on` unset, Sentry notified, no re-raise |
| `update_columns` raises in job | Same as above |
