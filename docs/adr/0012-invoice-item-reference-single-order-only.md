# ADR 0012 — InvoiceItem Reference Is Only Set for Single-Order Invoices

## Status

Accepted

## Context

`Commerce::InvoiceIssuance::Dispatch#build_invoice_items` collapses all order line
items from a batch of orders into one `InvoiceItem` row per `invoice_kind` (core,
charges, gratuity, deduction, commission). The `InvoiceItem` model has a polymorphic
`reference` association (backed by `reference_type` / `reference_id`) that points to
the source record that produced the line item — either a `Commerce::Order` for standard
customer invoices, or a `Commerce::Commission` for provider payout invoices.

When more than one order is invoiced together (multi-order batch via `force_recipient`),
a single collapsed `InvoiceItem` row represents the aggregate of that kind across
**all** orders in the batch. There is no unambiguous single source record to point
`reference` at — assigning it to any one order would be semantically incorrect.

`reference` is `optional: true` and the schema has a partial index only
`WHERE reference_id IS NOT NULL`, so `nil` is an intentional, valid state.

## Decision

Set `InvoiceItem#reference` only when the invoice covers exactly one order:

```ruby
reference = orders.one? ? orders.first : nil
```

For single-order invoices (the standard checkout path), the source order is
unambiguous and `reference` is set. For multi-order invoices, `reference` is `nil`.

## Consequences

**Positive**
- `reference` is never misleading — it either points to the exact source record or is
  absent.
- The single-order path (overwhelmingly the common case) carries full traceability.

**Negative / Trade-offs**
- Multi-order invoices have no line-item-level traceability back to individual orders.
  Order-level traceability is still available via `Invoice#orders` (the direct
  `has_many` stamped through `invoice_id`).

## Known Risk — Outbound Refund Invoices

`Commerce::Commission.orders_for(invoice)` uses two different strategies depending on
direction:

- **Inbound** invoices: traces orders via `invoice.orders` (the direct association).
- **Outbound** refund invoices: traces orders via
  `invoice.invoice_items.where(reference_type: "Commerce::Order").filter_map(&:reference)`
  because outbound dispatch does not stamp `invoice_id` on the originating orders.

If `dispatch_outbound` is ever called with `force_recipient` (multi-order outbound),
all `invoice_items` will have `reference: nil`. `Commission.orders_for` will return
`[]` and credit commission generation will **silently produce nothing** — no error,
no log entry.

**This path does not yet exist** — `Api::InvoicesController#create` only dispatches
inbound, and `force_recipient` on outbound has no current caller. However,
`dispatch_outbound` is a public method with no structural guard.

**Contract:** `dispatch_outbound` must not be called with `force_recipient` until
`Commission.orders_for` is updated to handle the multi-order outbound case (e.g. by
tracing through `Invoice#orders` for outbound invoices the same way inbound does, or
by stamping `invoice_id` during outbound dispatch).
