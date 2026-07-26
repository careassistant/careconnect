# Commerce Domain — Architecture

## TL;DR

The Commerce domain implements a complete order-to-payment-to-commission lifecycle for a multi-tenant care services platform. Orders capture what a customer purchased (services, products, adjustments); invoices are generated automatically when orders complete; payments against invoices drive the financial chain forward; and commissions are calculated for the attending provider based on catalog-defined rates. The entire flow is event-driven through ActiveRecord callbacks — `Order#on_completed` issues an invoice, `Payment#sync_invoice_payment_status!` transitions the invoice to paid, and `Invoice#on_paid` generates commissions or settles payouts. All monetary values are stored in Philippine Pesos (PHP) using the `money-rails` gem with integer cents.

## Domain Model Overview

```mermaid
erDiagram
    Order ||--o{ OrderItem : "has_many :line_items"
    Order }o--|| Customer : "belongs_to :customer (polymorphic)"
    Order }o--o| Provider : "belongs_to :attendant (polymorphic)"
    Order }o--o| Cashier : "belongs_to :cashier"
    Order }o--o| Invoice : "belongs_to :invoice"
    Order }o--o| Station : "belongs_to :station (polymorphic)"
    Order }o--o| ContactAddress : "belongs_to :delivery_address"

    OrderItem }o--o| CatalogItem : "belongs_to :catalog_item (polymorphic)"

    Invoice ||--o{ InvoiceItem : "has_many :invoice_items"
    Invoice ||--o{ Payment : "has_many :payments"
    Invoice ||--o{ Commission : "has_many :commissions"
    Invoice ||--o{ CommissionPayout : "has_many :commission_payouts"
    Invoice }o--|| Recipient : "belongs_to :recipient (polymorphic)"
    Invoice }o--o| Cashier : "belongs_to :cashier"

    InvoiceItem }o--o| Reference : "belongs_to :reference (polymorphic: Order or Commission)"

    Commission }o--|| Invoice : "belongs_to :invoice (source inbound)"
    Commission }o--|| Recipient : "belongs_to :recipient (polymorphic)"
    Commission ||--o{ CommissionPayout : "has_many :commission_payouts"
    Commission ||--o{ PayoutInvoice : "has_many :payout_invoices (through commission_payouts)"

    CommissionPayout }o--|| Commission : "belongs_to :commission"
    CommissionPayout }o--|| Invoice : "belongs_to :invoice (outbound payout)"

    Cashier ||--o{ Order : "has_many :orders"
    Cashier ||--o{ Invoice : "has_many :invoices"
    Cashier }o--|| Account : "belongs_to :account"
```

## Core Concepts

### Order (`Commerce::Order`)

The entry point for all commercial activity. An order represents a customer's request for services or products, assigned to an attendant (provider) at an optional station (table, room, seat). Orders follow a strict state machine from `draft` through `completed` or `cancelled`. When an order reaches `completed`, it automatically issues an inbound invoice to the customer. Orders are immutable once they reach a terminal status (`completed`, `cancelled`, `refunded`). Each order receives a unique receipt number (e.g. `ORD-2026-0001`) from a PostgreSQL sequence.

### OrderItem (`Commerce::OrderItem`)

Individual line items on an order. Items are classified into **core kinds** (service, product) and **adjustment kinds** (discount, surcharge, tax, tip, fee, penalty, voucher). Each item has a `direction` (debit or credit) that determines its sign in totals — core items default to debit, discounts and vouchers default to credit. Items support both fixed amounts (`unit_price * unit_qty`) and percentage-based calculations (`base_amount * rate`). Items can reference a `catalog_item` (polymorphic) for catalog-driven pricing and commission rate lookup.

### Invoice (`Commerce::Invoice`)

A financial document generated from one or more orders (inbound) or commissions (outbound). Invoices have a `direction`: **inbound** (customer pays business) or **outbound** (business pays provider/customer). Invoice items are summarized aggregates of order items grouped by kind — individual order items are not preserved on the invoice. When an inbound invoice transitions to `paid`, it generates commissions. When an outbound payout invoice is paid, it settles the associated commissions. Each invoice receives a unique receipt number (e.g. `INV-2026-0001`).

### InvoiceItem (`Commerce::InvoiceItem`)

Summarized line items on an invoice. Unlike order items which are granular, invoice items collapse multiple order items into one row per kind (core, charges, gratuity, deduction, commission). The `reference` polymorphic association points back to either the source `Order` (for standard invoices) or `Commission` (for payout invoices). A `DEFAULT_DIRECTIONS` hash controls automatic direction assignment on creation.

### Payment (`Commerce::Payment`)

Records individual payments against an invoice. Supports cash, credit card, and GCash methods. The `amount` is validated to not exceed the invoice's remaining unpaid balance. When a payment is marked `completed`, it calls `sync_invoice_payment_status!` which transitions the invoice to `partially_paid` or `paid` depending on total coverage. This is the trigger that bridges payments into the commission generation chain.

### Commission (`Commerce::Commission`)

Represents earnings owed to an attendant (provider) for services rendered. Generated automatically when an inbound invoice is paid. Each commission records a `base_amount` (sum of eligible core items), a `commission_rate` (weighted average across items), the calculated `commission_amount`, and a `tip_amount` (passed through in full). Commissions include `InvoiceIssuance` so they can generate their own outbound payout invoices. The `direction` field distinguishes debit commissions (normal earnings) from credit commissions (reversals on refunds).

### Daily Commission Guarantee

On-time providers are guaranteed a per-provider daily minimum commission
(`Provider::Profile#daily_guarantee_minimum`, default ₱500). The 40% service
rate itself is plain catalog configuration (`Catalog::Service#commission_rate = 40`,
with `max_commission_rate >= 40` and provider `commission_modifier = 0`) — the
commission engine is unchanged.

`Commerce::GuaranteeReconciliation` runs when the **last** open `Commerce::Cashier`
closes (`Commerce::GuaranteeReconciliationJob`), with a nightly cron fallback
(`Commerce::DailyGuaranteeSweepJob`, `config/recurring.yml`). For each provider
rostered that day (a `Calendar::WorkingHour` for the weekday or a non-cancelled
`Calendar::Event` on the date) and not flagged late, it sums the day's **debit,
non-guarantee** commission earnings (tips excluded) and, if below the provider's
minimum, creates a **guarantee** `Commission` (`guarantee: true`, `direction: :debit`)
for the shortfall. The guarantee is anchored to a per-day inbound source invoice
billed to the `Organization` (`reference: "GUARANTEE-<date>"`), which also serves as
the idempotency key (re-runs update the unpaid guarantee; a guarantee with payouts is
never mutated). Payout reuses the existing `dispatch_outbound` flow unchanged.

Lateness is recorded as an all-day `Calendar::Event` (title
`Calendar::Event::LATE_MARKER_TITLE`) created via the Assistant `mark_provider_late`
tool. Default = on time; only late days are recorded.

Providers marked unavailable for the day via `Provider::Profile#unavailable_on?`
(backed by a `Calendar::Schedule` absence created by `Calendar::Schedule.mark_unavailable!`)
are also skipped by reconciliation — they are skipped inside the reconciliation loop via
`Provider#unavailable_on?`, the same mechanism used to skip late-flagged providers.

### Manual Commission Entry

Organization admins can record commission a provider earned **outside this system**, so
balances carried over from a previous manual process can be paid out normally. Entry
happens on `/providers/:id/payouts`.

`Commerce::ManualCommissionEntry` creates a plain debit `Commission` flagged
`manual: true`, anchored to a synthetic inbound invoice billed to the `Organization`
(`reference: "MANUAL-<earned_on>"`, one per period), mirroring the guarantee anchor.
`base_amount` and `commission_rate` are zero; the full amount sits in `commission_amount`.
Because the row is an ordinary non-cancelled debit commission, `CommissionPayoutDispatch`
picks it up with **no changes to payout math**.

Entries are append-only. Corrections are made by cancelling
(`Commerce::ManualCommissionCancellation`) and re-entering — credit commissions are *not*
used, because both payout paths filter `.debit` and would silently ignore them, while both
already exclude `status: :cancelled`. Cancellation is refused once any payout is allocated
(`AlreadyPaid`) and on non-manual commissions (`NotManual`).

`GuaranteeReconciliation#day_earnings` excludes `manual: true` rows, so a carried-forward
balance entered today cannot suppress that provider's daily guarantee top-up.

API: `POST /api/providers/:provider_id/commissions` and
`DELETE /api/providers/:provider_id/commissions/:id` (cancels, never deletes), both gated to
`admin?` via `Commerce::CommissionPolicy`.

### CommissionPayout (`Commerce::CommissionPayout`)

A join/allocation table between `Commission` and an outbound `Invoice`. Enables partial and batch payouts — a single commission can be paid across multiple payout invoices, and one payout invoice can settle multiple commissions. After creation, it automatically recalculates the parent commission's payment status. Validates that the payout amount does not exceed the commission's remaining unpaid balance.

### Cashier (`Commerce::Cashier`)

Represents a cash register session tied to an `Account` and optionally a `Branch`. Tracks opening and closing cash balances and aggregates order and invoice totals. Has many orders and invoices (both nullable FKs so records survive cashier deletion).

#### Check-in / Check-out Lifecycle

- **Check-in** (`Commerce::CashierCheckin`) opens a new cashier with an `opening_cash_cents` float. Only one open cashier per account is permitted, enforced by a model validation (`single_open_cashier_per_account`, on create) and a partial unique index `index_open_cashier_per_account` on `commerce_cashiers (account_id) WHERE state = 'open'`.
- **Check-out** (`Commerce::CashierCheckout`) records the counted closing cash, snapshots the live `orders_total`/`invoices_total` into `orders_total_cents`/`invoices_total_cents`, sets `closed_at`, and transitions state to `closed`. Closing the last open cashier triggers `Commerce::GuaranteeReconciliationJob` via the existing `after_update` callback on `Commerce::Cashier`.
- **Auto-close** (`Commerce::CashierAutoCloseJob`, hourly cron) force-closes every open
  cashier at each organization's local midnight via `Commerce::CashierCheckout.call(cashier:, auto: true)`.
  The auto path records no counted cash (`closing_cash` is `nil`) and sets the `auto_closed`
  flag, distinguishing a system close from a human-counted check-out. Unlike the human
  check-out path, an auto-close does **not** trigger the `Cashier#after_update` reconciliation
  callback — at org-local midnight `Time.zone.today` has already rolled over to the new day,
  so reconciling "today" here would wrongly reconcile the near-zero-earnings day that just
  started. End-of-day guarantee reconciliation for the day that was just closed out is instead
  handled by `Commerce::DailyGuaranteeSweepJob`, which reconciles `Date.yesterday` at each
  org's local 01:00. A failure closing one cashier is logged and does not stop the remaining
  open cashiers in the same organization from being auto-closed.
- **`Current.cashier`** is lazily derived from the open cashier for `Current.account`. New `Commerce::Order` and `Commerce::Invoice` records are auto-assigned via `before_create { self.cashier ||= Current.cashier }` — an explicit `cashier:` argument always wins, and existing records are never reassigned.
- **Transport**: `Assistant::ChatChannel#checkin` / `#checkout` execute the respective service inline and broadcast a `cashier` payload (or `cashier_error`) over the channel. `BroadcastOnSubscribeJob` includes the current `cashier` and the org `currency` on subscribe. The org-level `currency` setting (`organizations.currency`, default `"PHP"`) drives money currency and UI labels.

## State Machines

### Order Statuses

```mermaid
stateDiagram-v2
    [*] --> draft
    draft --> pending
    draft --> cancelled
    pending --> confirmed
    pending --> cancelled
    confirmed --> in_progress
    confirmed --> cancelled
    in_progress --> checking_out
    in_progress --> cancelled
    checking_out --> completed
    checking_out --> cancelled
    completed --> refunded
```

| From | Allowed Transitions |
|------|-------------------|
| `draft` | `pending`, `cancelled` |
| `pending` | `confirmed`, `cancelled` |
| `confirmed` | `in_progress`, `cancelled` |
| `in_progress` | `checking_out`, `cancelled` |
| `checking_out` | `completed`, `cancelled` |
| `completed` | `refunded` |
| `cancelled` | _(terminal)_ |
| `refunded` | _(terminal)_ |

**Validation constraints:**
- Transitioning out of `draft` requires at least one core line item (service or product)
- `cancelled` requires a `cancellation_reason`
- `checking_out` keeps the order open (modifiable) — the cashier can add retail items before finalizing
- `completed` triggers automatic invoice issuance via `on_completed` (fires only here, not at `checking_out`)

### Invoice Statuses

```mermaid
stateDiagram-v2
    [*] --> draft
    draft --> issued
    draft --> void
    issued --> partially_paid
    issued --> paid
    issued --> void
    issued --> disputed
    partially_paid --> paid
    partially_paid --> void
    partially_paid --> disputed
    paid --> void
    disputed --> paid
    disputed --> void
    disputed --> written_off
```

| From | Allowed Transitions |
|------|-------------------|
| `draft` | `issued`, `void` |
| `issued` | `partially_paid`, `paid`, `void`, `disputed` |
| `partially_paid` | `paid`, `void`, `disputed` |
| `paid` | `void` |
| `void` | _(terminal)_ |
| `disputed` | `paid`, `void`, `written_off` |
| `written_off` | _(terminal)_ |

### Commission Statuses

Commission status is **derived, not transitioned** — `recalculate_payment_status!` sets it based on actual payout amounts:

| Status | Condition |
|--------|-----------|
| `pending` | No payouts yet (`paid_amount == 0`) |
| `partially_paid` | Some payouts but `remaining_amount > 0` |
| `paid` | `remaining_amount == 0` |
| `approved` | Manually approved (not used in automated flow) |
| `cancelled` | Manually cancelled |

### Payment Statuses

Simple lifecycle: `pending` → `completed` / `cancelled` / `failed`. Only `completed` payments trigger invoice status sync.

## Key Architectural Patterns

### InvoiceIssuance Concern

`InvoiceIssuance` is a reusable concern included by both `Order` and `Commission`. It provides a two-step API: configure at the class level with `issue_invoice_to`, then invoke with `issue_invoice.dispatch_inbound` or `issue_invoice.dispatch_outbound`.

**Class-level DSL** (`issue_invoice_to`):
- `recipient` — a symbol naming the method to call on each record to determine the invoice recipient and grouping key (`:customer` for orders, `:recipient` for commissions)
- `approve_commission_to:` — optional, names the method for commission routing (`:attendant` on orders)
- `line_items:` — a lambda that extracts line items from each record. Orders use the default (`->(o) { o.line_items.to_a }`). Commission overrides this to return `[commission]` itself, since a Commission duck-types as a line item.

**The `Dispatch` inner class** (extends `ApplicationBase` via `Dry::Initializer`):
1. Materializes the relation with `.to_a` once to avoid repeated DB queries
2. Guards multi-order calls: raises `ArgumentError "recipient required for multi-order invoices"` when `orders.size > 1 && force_recipient.nil?`
3. Groups records: if `force_recipient` is set, all orders are bucketed under that single recipient; otherwise groups by `group_by(&recipient)` (normal path)
4. For each recipient group, acquires an advisory lock via `with_record_lock`
5. Creates one `Invoice` per recipient inside a transaction
6. Builds invoice items by grouping line items by `invoice_kind` and summing `signed_amount`
7. Sets subtotal (core items only) and total (all items) on the invoice
8. Stamps `invoiced_at` and `invoice_id` on source records via `update_columns` (bypasses callbacks)

**`force_recipient` option**: `Dispatch` accepts an optional `force_recipient` (a `Customer::Record` or any polymorphic recipient). When present it overrides the normal per-order grouping — all orders are invoiced under that single recipient regardless of their individual `customer`. This is used by the checkout API when the cashier wants to bill multiple orders to a named recipient.

**Return value behavior**: Returns a single `Invoice` when there is exactly one recipient group, or an array of `Invoice` objects when multiple recipient groups are involved. This makes the common single-order case ergonomic (`invoice = order.issue_invoice.dispatch_inbound`) while supporting batch operations.

### TransitionStatusTo Concern

A lightweight, declarative state machine built on ActiveRecord validations — no gem dependencies.

**DSL**: `transition_status_to(from: [to, ...], ...)`

At the class level, it stores the transition map in `@status_transitions` and registers a `validate :status_transition_allowed, if: :status_changed?` callback. The validator reads `status_was` (the previous value) and checks if the new `status` is in the allowed list. If the record is new (`status_was.nil?`), the validation is skipped — any initial status is accepted.

The concern also provides a convenience method `transition_to!(new_status)` that calls `update!(status: new_status)`.

### StampStatusAt Concern

Automatically timestamps status transitions by writing `Time.current` to a `{status}_at` column whenever `status` changes and the corresponding column exists.

**Mechanism**: A `before_save` callback checks `status_changed?` and whether a column named `"#{status}_at"` exists in the table's attribute hash. If both conditions are true, it sets `self["#{status}_at"] = Time.current`.

This means adding a new status timestamp is zero-code: just add the database column (e.g. `disputed_at`) and the concern handles the rest. Not all statuses require timestamps — only those with a corresponding `_at` column get stamped.

### OrderLineItems Concern

Manages the order's line item collection and total calculations.

**Association configuration**: The `has_many :line_items` uses `autosave: true`, which means building items in memory via `order.line_items.build(...)` and calling `order.save!` persists everything atomically. Collection helper methods (`subtotal`, `total`, `adjustments_total`, `total_discounts`, `total_taxes`, `total_tips`) use `select` on the in-memory array (not SQL), so they reflect unsaved items during the save cycle.

**Percentage adjustments**: Before save, `compute_percentage_adjustments` iterates percentage-type adjustment items and sets their `base_amount` to the order's current subtotal. This ensures `OrderItem#compute_amount` (`base_amount * rate`) uses the correct reference value.

**Total recalculation**: `recalculate_totals` sets `self.subtotal` (core items only) and `self.total` (subtotal + adjustments) on the order before it is saved.

**Transition validation**: `line_items_present_for_transition` prevents advancing an order past `draft` unless at least one core kind item (service or product) exists. `draft` and `cancelled` are exempt.

### ReceiptNumberSequencing Concern

Generates human-readable, unique receipt numbers from a PostgreSQL sequence.

**DSL**: `receipt_number_sequence prefix: "ORD"`

At the class level, it derives the sequence name from the table name (`{table_name}_receipt_numbers_seq`), sets up a uniqueness validation on `receipt_number`, and registers a `before_create` callback.

**Format**: `{PREFIX}-{YEAR}-{SEQNO}` where `SEQNO` is zero-padded to 4 digits.
Example: `ORD-2026-0001`, `INV-2026-0042`.

The sequences are created in a dedicated migration (`CreateCommerceSequences`) using raw SQL `CREATE SEQUENCE` statements, separate from the table migrations. This decoupling allows sequences to be shared or reset independently.

## Data Flows

### Flow 1: Order → Invoice → Commission (Happy Path)

1. **Order created** — `Commerce::Order.create!(customer: customer, attendant: provider, status: :draft)`
2. **Line items added** — `order.line_items.build(kind: :service, unit_price: Money.new(5000), unit_qty: 2, description: "Haircut")` plus tax, tip, etc.
3. **Order saved** — `order.save!` triggers `compute_percentage_adjustments` and `recalculate_totals`, persists order + items atomically via `autosave: true`
4. **Status advanced** — `order.transition_to!(:pending)` → `:confirmed` → `:in_progress`. Each transition is validated by `TransitionStatusTo` and timestamped by `StampStatusAt`
4a. **Provider finishes session** — `Calendar::CheckoutOrderJob` transitions the order to `checking_out`. The sale stays open; `StampStatusAt` writes `checking_out_at`. No invoice yet. The cashier may add retail items (e.g. products) via `Commerce::ChatAgent::Tools::AddLineItem` before finalizing.
4b. **Cashier finalizes** — `Commerce::FinalizeOrderJob` (called via `Commerce::ChatAgent::Tools::FinalizeCheckout`) transitions the order to `completed`.
5. **on_completed fires** — `after_update` callback checks `saved_change_to_status?` and `completed?`, then calls `issue_invoice.dispatch_inbound`
6. **Idempotency guard** — `on_completed` checks `self.class.where(id:, invoice_id: nil).none?` to prevent duplicate invoicing on retries
7. **InvoiceIssuance::Dispatch** — Groups by customer, acquires advisory lock, creates `Commerce::Invoice(direction: :inbound, recipient: customer)`
8. **Invoice items built** — Order items grouped by `invoice_kind` (core/charges/gratuity/deduction), summed, and collapsed into one `InvoiceItem` per kind
9. **Invoice finalized** — `subtotal` and `total` calculated from invoice items; `invoiced_at` and `invoice_id` stamped on the order via `update_columns`
10. **Invoice issued** — The invoice is created in `draft` status. A separate process transitions it to `issued` (e.g. cashier workflow)
11. **Payment recorded** — `Commerce::Payment.create!(invoice: invoice, amount: invoice.total, method: :cash, status: :completed)`
12. **sync_invoice_payment_status!** — Payment's `after_save` checks total paid vs invoice total, transitions invoice to `:paid`
13. **on_paid fires** — Invoice's `after_update` callback detects paid status, calls `generate_commissions!`
14. **Commission.generate_from(invoice)** — Iterates orders via `invoice.orders`, calculates per-order commission from catalog item rates + provider modifier, creates `Commerce::Commission(direction: :debit, status: :pending)`

### Flow 2: Invoice Payment → Partial and Full Payment

1. **First payment** — `Payment.create!(invoice: invoice, amount: Money.new(5000), method: :cash, status: :completed)`
2. **Validation** — `monetize` validates `amount <= unpaid_amount` (invoice total minus completed payments)
3. **sync_invoice_payment_status!** — Total paid (5000) < invoice total → `invoice.transition_to!(:partially_paid)` (only if invoice was `issued`)
4. **Second payment** — `Payment.create!(invoice: invoice, amount: remaining, method: :gcash, status: :completed)`
5. **sync_invoice_payment_status!** — Total paid now >= invoice total → `invoice.transition_to!(:paid)`
6. **on_paid fires** — Triggers commission generation (see Flow 1, step 13-14)

**Edge cases:**
- Zero-amount payments are rejected (`other_than: 0`)
- Overpayments are rejected (`less_than_or_equal_to: :unpaid_amount`)
- Only `completed` payments count toward the total; `pending`/`cancelled`/`failed` are ignored
- The `after_save` (not `after_create`) hook means re-completing a previously failed payment also triggers sync

### Flow 3: Provider Payout (Commission → Outbound Invoice)

1. **Commissions accumulated** — After inbound invoices are paid, commissions exist with `status: :pending` and `direction: :debit`
2. **Payout initiated** — `Commerce::Commission.issue_invoice([c1, c2, c3]).dispatch_outbound`
3. **InvoiceIssuance::Dispatch** — Groups commissions by `:recipient` (provider). Commission's `line_items` lambda returns `[commission]` (self-as-line-item)
4. **Invoice items built** — Each commission duck-types as a line item (`invoice_kind` → `:commission`, `signed_amount` → commission amount, `description` → "Commission 15%"). Grouped and collapsed into invoice items
5. **Outbound invoice created** — `Commerce::Invoice(direction: :outbound, recipient: provider)` with `invoice_items` referencing the commissions
6. **CommissionPayout created** — `Commerce::CommissionPayout.create!(commission: c1, invoice: payout_invoice, amount: c1.total_payout_amount)` — one payout record per commission
7. **recalculate_payment_status!** — `CommissionPayout`'s `after_create` triggers `commission.recalculate_payment_status!`, which checks `remaining_amount` and updates status to `:paid` or `:partially_paid`
8. **Payout invoice paid** — When the outbound invoice is paid, `on_paid` calls `settle_commissions!` which iterates `paid_commissions` (through commission_payouts) and recalculates each commission's status

### Flow 5: Checkout Payment via API

The `POST /api/invoices` endpoint wraps the entire checkout-to-payment sequence in a single transaction, replacing the multi-step callback chain for cashier-initiated checkouts.

1. **Request received** — `{ order_ids: [1, 2], recipient_name: "Alice", payment: { method: "cash", tendered_cents: 90000 } }`
2. **Validation guards** (each returns early with a 4xx if it fails):
   - `order_ids` must be present
   - For multiple orders, `recipient_name` must be present
   - All order IDs must resolve to existing `Commerce::Order` records
   - All orders must be in `checking_out` status (not yet `completed`)
3. **Transaction begins** — `ApplicationRecord.transaction`
4. **Recipient resolved** — For a single order the recipient is implicit (derived naturally from `order.customer` by `issue_invoice_to :customer`). For multiple orders, `Customer::Record.find_or_create_by!(name: recipient_name)` is called.
5. **Invoice issued** — `Commerce::Order.where(id: order_ids).issue_invoice(recipient: recipient).dispatch_inbound` creates the invoice and its items (see InvoiceIssuance flow above). The `invoice_id` and `invoiced_at` are stamped on all orders.
6. **Orders completed** — `orders.each { |o| o.update!(status: :completed) }`. Because `invoice_id` was already set in step 5, the `on_completed` idempotency guard (`where(id:, invoice_id: nil).none?`) fires and the auto-issuance callback is a no-op — no duplicate invoice.
7. **Payment recorded** — `invoice.payments.create!(method:, amount: invoice.total, tendered_cents:, change_cents: tendered_cents - invoice.total_cents)`. Raises `ActiveRecord::RecordInvalid` on failure, rolling back the entire transaction.
8. **Response** — `201 Created` with the serialized invoice.

### Flow 4: Refund Flow (Outbound to Customer)

1. **Refund invoice dispatched** — An outbound invoice is created with the customer as recipient: `order.issue_invoice.dispatch_outbound`
2. **Invoice created** — `Commerce::Invoice(direction: :outbound, recipient: customer)`
3. **Refund invoice paid** — When paid, `on_paid` fires. Since `inbound?` is false and `payout_invoice?` is false (recipient is a customer, not a provider), it falls through to `generate_commissions!`
4. **Credit commissions created** — `Commission.generate_from(refund_invoice)` creates commissions with `direction: :credit`, effectively reversing the provider's earnings from the original order

## Money and Currency

All monetary values use the `money-rails` gem (`monetize` macro) stored as integer cents with a companion `_currency` column.

**Default currency**: PHP (Philippine Peso) — set at the database column level via `default: "PHP"` on all `_currency` columns.

**`signed_amount` convention**: Throughout the domain, `signed_amount` returns positive for `debit` items and negative for `credit` items. This enables simple summation: `items.sum(&:signed_amount)` gives the net total with proper accounting signs. This convention is used on `OrderItem`, `InvoiceItem`, and `Commission`.

**Monetized fields by model**:
| Model | Fields |
|-------|--------|
| Order | `subtotal_cents`, `total_cents` |
| OrderItem | `base_amount_cents`, `unit_price_cents`, `amount_cents` |
| Invoice | `subtotal_cents`, `total_cents` |
| InvoiceItem | `amount_cents` |
| Payment | `amount_cents` |
| Commission | `base_amount_cents`, `commission_amount_cents`, `tip_amount_cents` |
| CommissionPayout | `amount_cents` |
| Cashier | `opening_cash_cents`, `closing_cash_cents`, `orders_total_cents`, `invoices_total_cents` |

## Concurrency and Idempotency

### Advisory Locking (`with_record_lock`)

`InvoiceIssuance::Dispatch#create_invoice` wraps invoice creation in `rcpt.with_record_lock { ... }`. This acquires a PostgreSQL advisory lock scoped to `{tenant}/{table_name}_{id}`, preventing concurrent requests from creating duplicate invoices for the same recipient. The lock is tenant-aware (uses `Apartment::Tenant.current` prefix) to avoid cross-tenant lock collisions.

### `on_completed` Idempotency Guard

`Order#on_completed` checks `self.class.where(id:, invoice_id: nil).none?` before issuing an invoice. This DB-level check (not in-memory) prevents duplicate invoice creation if the callback fires multiple times or a concurrent process has already set `invoice_id`.

### `update_columns` Rationale

`InvoiceIssuance::Dispatch#finalize_invoice` uses `update_columns` to stamp `invoiced_at` and `invoice_id` on orders. This bypasses ActiveRecord callbacks and validations intentionally — re-triggering order callbacks during invoice finalization would cause infinite loops, and the order has already passed validation. Only the timestamp and FK link need updating.

### `CommissionPayout` Over-allocation Guard

`CommissionPayout` validates that `amount <= commission.remaining_amount`, preventing over-allocation even if concurrent payout creation occurs. Since `remaining_amount` is computed from a SQL sum (`commission_payouts.sum(:amount_cents)`), it reflects the latest state including any payouts committed by other transactions.

## Examples

### Example 1: Creating and completing an order

```ruby
# 1. Create the order
order = Commerce::Order.create!(
  customer: Customer::Record.find(1),
  attendant: Provider::Profile.find(1),
  status: :draft
)

# 2. Add line items (autosave: true persists them with order.save!)
order.line_items.build(
  kind: :service,
  description: "Haircut",
  unit_price: Money.new(500_00),
  unit_qty: 1,
  catalog_item: Catalog::Service.find(1)
)
order.line_items.build(
  kind: :tax,
  description: "VAT 12%",
  amount_type: :percentage,
  unit_price: Money.new(12)  # 12% rate stored as Money
)
order.line_items.build(
  kind: :tip,
  description: "Tip",
  unit_price: Money.new(50_00),
  unit_qty: 1
)
order.save! # persists order + items, recalculates totals

# 3. Advance through states
order.transition_to!(:pending)    # pending_at stamped
order.transition_to!(:confirmed)  # confirmed_at stamped
order.transition_to!(:in_progress) # in_progress_at stamped
order.transition_to!(:completed)  # completed_at stamped → on_completed fires

# 4. Invoice is automatically issued
order.reload
order.invoice          # => Commerce::Invoice (inbound, draft)
order.invoiced_at      # => 2026-03-28 ...
order.invoice.total    # => Money.new(560_00) (500 service + 60 tax + 50 tip - 50 tip credit... depends on items)
```

### Example 2: Recording a payment

```ruby
invoice = order.invoice
invoice.transition_to!(:issued)  # issued_at stamped

# Partial payment
Payment.create!(
  invoice: invoice,
  amount: Money.new(300_00),
  method: :cash,
  status: :completed
)
invoice.reload.status  # => "partially_paid"

# Remaining payment
Payment.create!(
  invoice: invoice,
  amount: invoice.payments.completed.sum(:amount_cents)
           .then { |paid| invoice.total - Money.new(paid) },
  method: :gcash,
  status: :completed
)
invoice.reload.status  # => "paid"
# on_paid fires → commissions generated for the attendant
```

### Example 3: Provider payout

```ruby
# Find unpaid commissions for a provider
provider = Provider::Profile.find(1)
commissions = Commerce::Commission.where(recipient: provider, status: :pending)

# Generate outbound payout invoice
payout_invoice = Commerce::Commission
  .issue_invoice(commissions.to_a)
  .dispatch_outbound
# => Commerce::Invoice (outbound, recipient: provider)

# Create payout allocation records
commissions.each do |c|
  Commerce::CommissionPayout.create!(
    commission: c,
    invoice: payout_invoice,
    amount: c.total_payout_amount
  )
end
# Each commission is now :paid (recalculate_payment_status! fired)

# When the payout invoice is paid:
payout_invoice.transition_to!(:issued)
Commerce::Payment.create!(
  invoice: payout_invoice,
  amount: payout_invoice.total,
  method: :cash,
  status: :completed
)
# settle_commissions! recalculates all linked commissions
```

### Example 4: Multi-order invoice dispatch

```ruby
# --- Natural grouping (no force_recipient) ---
# Two orders for the same customer — one invoice
o1 = Commerce::Order.find(1)  # customer: Alice, total: 500
o2 = Commerce::Order.find(2)  # customer: Alice, total: 300

invoice = Commerce::Order.where(id: [o1.id, o2.id]).issue_invoice.dispatch_inbound
# => Single Commerce::Invoice (total: 800, recipient: Alice)
# Invoice items have reference: nil (multi-order, no single reference)

# Two orders for different customers — two invoices
o3 = Commerce::Order.find(3)  # customer: Alice
o4 = Commerce::Order.find(4)  # customer: Bob

invoices = Commerce::Order.where(id: [o3.id, o4.id]).issue_invoice.dispatch_inbound
# => [Commerce::Invoice (Alice), Commerce::Invoice (Bob)]

# --- Force recipient (API checkout path) ---
# Multi-order but billed to a named recipient regardless of individual customers
billing_customer = Customer::Record.find_or_create_by!(name: "Acme Corp")
invoice = Commerce::Order
  .where(id: [o1.id, o2.id])
  .issue_invoice(recipient: billing_customer)
  .dispatch_inbound
# => Single Commerce::Invoice (total: 800, recipient: billing_customer)

# Without force_recipient, multi-order dispatch raises ArgumentError:
Commerce::Order.where(id: [o1.id, o2.id]).issue_invoice.dispatch_inbound
# => raises ArgumentError "recipient required for multi-order invoices"
```

## REST API

All endpoints are under `/api/` and require account authentication (`authenticate_account!`) plus tenant switching (`switch_tenant!`). Errors are returned as `{ error: :symbol_key }` with an optional `details` key.

### `DELETE /api/orders/:order_id/line_items/:id`

Removes a line item from a `checking_out` order and recalculates totals.

| Rule | Error key | Status |
|------|-----------|--------|
| Order must be `modifiable?` (i.e. `checking_out`) | `:order_not_modifiable` | 422 |
| Order must have more than one line item | `:last_item` | 422 |
| Order not found | `:order_not_found` | 404 |
| Line item not found on order | `:line_item_not_found` | 404 |

**Success**: `204 No Content`. After destroy, `order.save!` recalculates subtotal and total.

### `POST /api/invoices`

Creates an invoice for one or more `checking_out` orders and records the payment — all in a single transaction.

**Request body** (`application/json`):
```json
{
  "order_ids": [1, 2],
  "recipient_name": "Acme Corp",
  "payment": {
    "method": "cash",
    "tendered_cents": 90000
  }
}
```

`recipient_name` is required only when `order_ids` has more than one entry. For a single order the recipient is derived from the order's customer.

| Rule | Error key | Status |
|------|-----------|--------|
| `order_ids` blank | `:order_ids_blank` | 422 |
| Multiple orders but no `recipient_name` | `:recipient_name_required` | 422 |
| Any order ID not found | `:orders_not_found` + `details: { order_ids: [...] }` | 404 |
| Any order not in `checking_out` | `:orders_not_ready` + `details: { order_ids: [...], statuses: {...} }` | 422 |
| Payment validation fails | `{ errors: [...] }` | 422 |

**Success**: `201 Created` with serialized `Commerce::Invoice`.

### `GET /api/invoices/:id`

Returns a serialized invoice.

| Rule | Error key | Status |
|------|-----------|--------|
| Invoice not found | `:invoice_not_found` | 404 |

**Success**: `200 OK` with serialized `Commerce::Invoice`.

## Schema Reference

### `commerce_orders`

| Column | Type | Notes |
|--------|------|-------|
| `id` | bigint | PK |
| `subtotal_cents` / `_currency` | integer / string | Monetized, default 0 / "PHP" |
| `total_cents` / `_currency` | integer / string | Monetized, default 0 / "PHP" |
| `status` | string | Enum, default "draft", indexed |
| `receipt_number` | string | Unique index |
| `customer_type` / `customer_id` | string / bigint | Polymorphic, partial index |
| `created_by_type` / `created_by_id` | string / bigint | Polymorphic |
| `cashier_id` | bigint | FK (class-level, not DB FK), partial index |
| `attendant_type` / `attendant_id` | string / bigint | Polymorphic, partial index |
| `station_type` / `station_id` | string / bigint | Polymorphic, partial index |
| `delivery_address_id` | bigint | Partial index |
| `cancelled_by_type` / `cancelled_by_id` | string / bigint | Polymorphic |
| `invoice_id` | bigint | Links to generated invoice, indexed |
| `cancellation_reason` | string | Required when cancelled |
| `notes` | text | |
| `pending_at` | datetime | StampStatusAt |
| `confirmed_at` | datetime | StampStatusAt |
| `in_progress_at` | datetime | StampStatusAt |
| `checking_out_at` | datetime | StampStatusAt |
| `completed_at` | datetime | StampStatusAt |
| `cancelled_at` | datetime | StampStatusAt |
| `refunded_at` | datetime | StampStatusAt |
| `invoiced_at` | datetime | Set by InvoiceIssuance |

### `commerce_order_items`

| Column | Type | Notes |
|--------|------|-------|
| `id` | bigint | PK |
| `base_amount_cents` / `_currency` | integer / string | For percentage calculations |
| `unit_price_cents` / `_currency` | integer / string | Price per unit or percentage rate |
| `amount_cents` / `_currency` | integer / string | Computed: `unit_price * qty` or `base * rate` |
| `kind` | string | Enum (service/product/discount/surcharge/tax/tip/fee/penalty/voucher), default "service", indexed |
| `direction` | string | Enum (debit/credit), not null, indexed |
| `amount_type` | string | Enum (fixed/percentage), default "fixed", not null |
| `order_id` | bigint | FK → `commerce_orders`, not null, indexed |
| `catalog_item_type` / `catalog_item_id` | string / bigint | Polymorphic, partial index |
| `description` | string | Required |
| `unit_qty` | integer | Default 1, not null, must be > 0 |

### `commerce_invoices`

| Column | Type | Notes |
|--------|------|-------|
| `id` | bigint | PK |
| `subtotal_cents` / `_currency` | integer / string | Core items only |
| `total_cents` / `_currency` | integer / string | All items |
| `receipt_number` | string | Unique index |
| `status` | string | Enum, default "draft", indexed |
| `direction` | string | Enum (inbound/outbound), indexed |
| `recipient_type` / `recipient_id` | string / bigint | Polymorphic, partial index |
| `cashier_id` | bigint | Partial index |
| `billing_address_id` | bigint | Partial index |
| `reference` | string | Partial index |
| `position` | integer | For ordering (acts_as_list) |
| `issued_at` | datetime | StampStatusAt |
| `partially_paid_at` | datetime | StampStatusAt |
| `paid_at` | datetime | StampStatusAt |
| `void_at` | datetime | StampStatusAt |
| `disputed_at` | datetime | StampStatusAt |
| `written_off_at` | datetime | StampStatusAt |

### `commerce_invoice_items`

| Column | Type | Notes |
|--------|------|-------|
| `id` | bigint | PK |
| `amount_cents` / `_currency` | integer / string | |
| `kind` | string | Enum (core/charges/gratuity/deduction/commission), indexed |
| `direction` | string | Enum (debit/credit), indexed |
| `invoice_id` | bigint | FK, indexed |
| `reference_type` / `reference_id` | string / bigint | Polymorphic (Order/Commission), partial index |
| `description` | string | Required |

### `commerce_commissions`

| Column | Type | Notes |
|--------|------|-------|
| `id` | bigint | PK |
| `recipient_type` / `recipient_id` | string / bigint | Polymorphic (Provider/Customer), partial index |
| `invoice_id` | bigint | FK → `commerce_invoices`, not null, indexed |
| `status` | string | Enum, indexed |
| `direction` | string | Enum (debit/credit), indexed |
| `commission_rate` | integer | Effective weighted rate (percentage as integer) |
| `base_amount_cents` / `_currency` | integer / string | Sum of eligible core item amounts |
| `commission_amount_cents` / `_currency` | integer / string | Calculated commission |
| `tip_amount_cents` / `_currency` | integer / string | Tips passed through in full |
| `guarantee` | boolean | Marks a daily-minimum top-up; excluded from the earnings aggregate. Default false, indexed |
| `manual` | boolean | Marks an admin-entered carried-forward balance; excluded from guarantee earnings. Default false, indexed |
| `note` | string | Free-text label for a manual entry (e.g. "May 2026 paper ledger") |
| `earned_on` | date | Period a manual entry's money is from; keys the anchor invoice. Display only |
| `completed_at` | datetime | |
| `cancelled_at` | datetime | |
| `invoiced_at` | datetime | Set when payout invoice created |

### `commerce_commission_payouts`

| Column | Type | Notes |
|--------|------|-------|
| `id` | bigint | PK |
| `commission_id` | bigint | FK → `commerce_commissions`, not null, indexed |
| `invoice_id` | bigint | FK → `commerce_invoices`, not null, indexed |
| `amount_cents` / `_currency` | integer / string | Allocation amount, must be > 0 |

### `commerce_payments`

| Column | Type | Notes |
|--------|------|-------|
| `id` | bigint | PK |
| `method` | string | Enum (cash/credit_card/gcash), default "cash", indexed |
| `status` | string | Enum (pending/completed/cancelled/failed), default "pending", indexed |
| `amount_cents` / `_currency` | integer / string | Validated against unpaid balance |
| `tendered_cents` / `_currency` | integer / string | Cash tendered; required for `cash` payments |
| `change_cents` / `_currency` | integer / string | Change due (`tendered - amount`); required for `cash` payments |
| `invoice_id` | bigint | FK, indexed |
| `description` | string | |
| `completed_at` | datetime | |
| `cancelled_at` | datetime | |
| `failed_at` | datetime | |

### `commerce_cashiers`

| Column | Type | Notes |
|--------|------|-------|
| `id` | bigint | PK |
| `state` | string | Enum (open/closed), default "open", indexed |
| `branch_id` | bigint | Optional, indexed |
| `account_id` | bigint | Indexed |
| `opening_cash_cents` / `_currency` | integer / string | |
| `closing_cash_cents` / `_currency` | integer / string | |
| `orders_total_cents` / `_currency` | integer / string | |
| `invoices_total_cents` / `_currency` | integer / string | |

### PostgreSQL Sequences

| Sequence Name | Used By |
|--------------|---------|
| `commerce_orders_receipt_numbers_seq` | `Commerce::Order` |
| `commerce_invoices_receipt_numbers_seq` | `Commerce::Invoice` |

## Testing Approach

### Spec Coverage

| Spec File | Status | Coverage |
|-----------|--------|----------|
| `spec/models/commerce/order_spec.rb` | Active | Receipt numbers, enums, transitions, StampStatusAt, cancellation, modifiability, line item validation, invoice issuance, line item totals |
| `spec/models/commerce/order_item_spec.rb` | Active | Validations, enums, compute_amount, signed_amount, default direction, order modifiability, core/adjustment/discount/invoice_kind classification, percentage_display |
| `spec/models/commerce/invoice_spec.rb` | Pending | Needs tests for: status transitions, on_paid, generate_commissions!, settle_commissions!, customer_invoice?, payout_invoice? |
| `spec/models/commerce/invoice_item_spec.rb` | Active | Validations, enums, signed_amount, default direction |
| `spec/models/commerce/payment_spec.rb` | Pending | Needs tests for: amount validation (unpaid_amount ceiling), sync_invoice_payment_status!, partial/full payment scenarios |
| `spec/models/commerce/commission_spec.rb` | Pending | Needs tests for: generate_from, accumulate_item_amounts, commission calculation, recalculate_payment_status!, remaining_amount |
| `spec/models/commerce/commission_payout_spec.rb` | Active | Validations, amount ceiling, after_create status recalculation |
| `spec/models/commerce/cashier_spec.rb` | Active | Enums, orders_total, invoices_total |
| `spec/models/commerce/concerns/invoice_issuance_spec.rb` | Active | force_recipient grouping, ArgumentError on multi-order without recipient, single-order without recipient allowed |
| `spec/requests/api/orders/line_items_spec.rb` | Active | Destroy: success, order not found, line item not found, order not modifiable, last item guard |
| `spec/requests/api/invoices_spec.rb` | Active | POST: success (single + multi-order), missing order_ids, missing recipient_name, orders not found, orders not ready, payment validation failure; GET: success, not found |
| `spec/domains/commerce/services/guarantee_reconciliation_spec.rb` | Active | Guarantee upsert, idempotency, late-provider exclusion, last-cashier-close gate |
| `spec/domains/commerce/services/manual_commission_entry_spec.rb` | Active | Manual debit creation, anchor invoice reuse per period, amount/earned_on/tenant validation |
| `spec/domains/commerce/services/manual_commission_cancellation_spec.rb` | Active | Cancel + stamp, NotManual, AlreadyPaid, anchor and siblings untouched |
| `spec/requests/api/providers/commissions_spec.rb` | Active | Create/cancel happy paths, each error key, non-admin rejection |

### Factory Patterns

All factories are in `spec/factories/commerce/` and follow the `commerce_` prefix convention. Key traits:
- Order: `:pending`, `:confirmed`, `:in_progress`, `:completed`, `:cancelled`, `:with_service_item`, `:with_product_item`
- OrderItem: `:service`, `:product`, `:discount`, `:tax`, `:tip`, `:percentage`
- Invoice: `:inbound`, `:outbound`, `:issued`, `:partially_paid`, `:paid`, `:void`
- Commission: `:approved`, `:partially_paid`, `:paid`, `:cancelled`, `:credit`
- Payment: `:completed`, `:cancelled`, `:failed`, `:credit_card`, `:gcash`
- Cashier: `:closed`
