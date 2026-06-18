# Receipt Sequence Annual Reset — Design

**Date:** 2026-06-18
**Status:** Approved

## Problem

PostgreSQL sequences used for receipt numbers (`commerce_orders_receipt_numbers_seq`, `commerce_invoices_receipt_numbers_seq`) accumulate monotonically across years. Receipt numbers embed the year — `ORD-2026-0001` — so each year should restart from `0001`. Without a reset, year-over-year numbers keep climbing (e.g. `ORD-2027-5432`) instead of resetting to `ORD-2027-0001`.

## Context

- **Concern**: `Commerce::ReceiptNumberSequencing` — assigns receipt numbers in `before_create` via `SELECT nextval(...)`. Format: `PREFIX-YEAR-SEQNO`.
- **Models**: `Commerce::Order` (prefix `ORD`) and `Commerce::Invoice` (prefix `INV`) both include the concern.
- **Multi-tenancy**: Sequences live inside each organization's Apartment schema. Reset must happen per-tenant.
- **GoodJob**: Already configured with `enable_cron: true`; cron entries are defined inline in `config/initializers/good_job.rb`.
- **Existing cron convention**: UTC times adjusted for Manila timezone (UTC+8). `0 16 * * *` = midnight Manila.

## Approach

Single GoodJob that iterates all organizations, switches into each tenant schema, and resets both sequences. Per-tenant errors are reported and isolated — one failing tenant does not abort the others.

Rejected alternatives:
- **Orchestrator + per-tenant child jobs** — over-engineered for a handful of tenants running once a year.
- **`Apartment::Tenant.each` direct iteration** — bypasses `org.switch` (which sets schema + timezone/locale) and loses alignment with existing patterns.

## Design

### Job

**File**: `app/jobs/commerce/reset_receipt_sequences_job.rb`

```ruby
class Commerce::ResetReceiptSequencesJob < ApplicationJob
  queue_as :cron

  def perform
    Organization.find_each do |org|
      org.switch do
        conn = ActiveRecord::Base.connection
        conn.execute("ALTER SEQUENCE commerce_orders_receipt_numbers_seq RESTART WITH 1")
        conn.execute("ALTER SEQUENCE commerce_invoices_receipt_numbers_seq RESTART WITH 1")
      end
    rescue => e
      Rails.error.report(e, context: { organization: org.tenant_name })
    end
  end
end
```

- `find_each` avoids loading all organizations into memory.
- `org.switch` sets the Apartment search path, timezone, and locale — consistent with how `create_tenant!` originally created the sequences.
- `rescue` inside the `find_each` block isolates per-tenant failures; each error is reported via `Rails.error` (same as the GoodJob thread error handler).

### Cron Registration

Added to `config/initializers/good_job.rb` inside `config.good_job.cron`:

```ruby
reset_receipt_sequences: {
  class: "Commerce::ResetReceiptSequencesJob",
  cron: "0 16 31 12 *",   # Jan 1, 00:00 Manila (UTC+8)
  queue: "cron"
}
```

**Cron derivation**: Jan 1 00:00 Manila = Dec 31 16:00 UTC → `0 16 31 12 *`.

### Why the reset is safe

The year is baked into the receipt number at generation time (`Time.current.year`). Resetting the sequence to 1 on Jan 1 produces `ORD-2027-0001`, which cannot conflict with the previous year's `ORD-2026-XXXX` because of the year component. The `validates :receipt_number, uniqueness: true` guard on the model provides a second safety net.

## Testing

**Spec**: `spec/jobs/commerce/reset_receipt_sequences_job_spec.rb`

- Two tenant organizations, sequences pre-advanced past 1.
- After `perform`, both sequences restart at 1 in both tenants.
- If one tenant's reset raises, the other tenant is still reset (error isolation).
