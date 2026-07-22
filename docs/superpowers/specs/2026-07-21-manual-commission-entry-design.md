# Manual Commission Entry — Design

**Date:** 2026-07-21
**Status:** Approved (design)
**Domain:** Commerce (back-office)

## Goal

Let an organization admin manually record commission a provider earned **outside this
system**, so balances carried over from the previous manual/paper process can be paid out
through the existing payout flow. Entry happens on the provider's existing payouts page.

Scope is deliberately narrow: record a carried-forward amount, see it, cancel it if wrong.
No bulk import, no CSV, no reporting changes.

## Context

`Commerce::Commission` is today only ever created by `Commission.generate_from(invoice)`,
fired from `Invoice#on_paid`. It cannot stand alone — `belongs_to :invoice` is
`null: false` at the DB level.

There is already one commission that has no order behind it. `Commerce::GuaranteeReconciliation`
creates daily-guarantee commissions anchored to a synthetic **inbound invoice billed to the
`Organization`**, keyed by `reference: "GUARANTEE-<date>"`, with `base_amount: 0` and
`commission_rate: 0`. Manual entry reuses that shape exactly.

The payout side already exists end to end and is **not modified by this work**:

- `Commerce::CommissionPayoutDispatch` — allocates a cash amount oldest-first across unpaid
  commissions, creating `CommissionPayout` rows against a new outbound invoice.
- `API::Providers::PayoutsController` — `index` / `create` / `show`.
- `ProviderPayoutsPage.tsx` + `PayOutDialog.tsx` at `/providers/:id/payouts`.

Because both payout paths query commissions by `recipient` and `direction: :debit`, a
manual debit commission flows into outstanding totals and payout allocation for free.

## Decisions

| Question | Decision | Rationale |
|---|---|---|
| What is entered | One opening balance per provider, per entry | Migration is a carried-forward figure, not a reconstructed job history |
| Multiple entries | Yes — append-only, no uniqueness constraint | Batches surface over time; `outstanding` simply sums them |
| Correcting a mistake | Cancel the entry, add a replacement | `status: :cancelled` is **already** excluded by both payout paths — zero changes to money code |
| Distinguishing entries | `note` + `earned_on` | With several rows per provider, `created_at` alone makes cancelling the right one risky |
| Marking manual entries | New `manual` boolean column | Mirrors the existing `guarantee` column; keeps the flag on the row, no joins |
| Where in the UI | Existing `/providers/:id/payouts` page | Admin is already looking at that provider's outstanding total |
| Who may do it | `admin?` via ActionPolicy | Matches `Catalog::ServicePolicy`; the request said "organization admin" |

### Rejected: credit-commission corrections

Initially considered, then rejected on evidence. Both payout paths filter to **debit only**:

- `CommissionPayoutDispatch#unpaid_commissions` → `Commerce::Commission.debit.where(recipient:)`
- `PayoutsController#unpaid_commissions_all` → `.debit`

A `credit` correction would therefore be **invisible** to outstanding totals and to payout
allocation — the correction would silently not reduce what the provider is owed. Making it
work would mean editing `CommissionPayoutDispatch#outstanding`, its allocation loop, and
`PayoutsController#summary` — money code that currently only ever sees refund credits.

Cancellation achieves the same outcome with no money-code changes, because both paths
already carry `.where.not(status: :cancelled)`.

## Schema

Single migration on `commerce_commissions`:

```ruby
add_column :commerce_commissions, :manual,    :boolean, default: false, null: false
add_column :commerce_commissions, :note,      :string
add_column :commerce_commissions, :earned_on, :date
add_index  :commerce_commissions, :manual
```

`created_at` remains the honest entry timestamp. `earned_on` is the period the money is
*from*, and is used only for display and for keying the anchor invoice. No payout logic
reads it.

## The anchor invoice

Every commission needs a source invoice. Manual entries share one per `earned_on` period:

```ruby
TenantMissing = Class.new(StandardError)

def anchor_invoice
  raise TenantMissing if Organization.current.blank?

  Commerce::Invoice.with_advisory_lock!(
    "#{Apartment::Tenant.current}:manual_commission:#{earned_on.iso8601}",
    transaction: true
  ) do
    Commerce::Invoice.find_or_create_by!(
      direction: :inbound,
      recipient: Organization.current,
      reference: "MANUAL-#{earned_on.iso8601}"
    ) { |invoice| invoice.status = :issued }
  end
end
```

There is no "invoice not found" failure mode — the first entry for a period mints the
anchor, later entries find and reuse it.

**Why the class-level lock, not `with_record_lock`.** `with_record_lock` is an *instance*
method keyed on `"#{tenant}/#{table_name}_#{id}"`, so `Organization.current.with_record_lock`
would (a) lock the entire organization record, far coarser than needed, and (b) acquire the
lock on the **wrong connection** — `Organization` is Apartment-excluded and pinned to the
`public` schema, while the transaction lives on the tenant connection. `Calendar::Event#lock_owner_schedule`
documents this exact trap and uses the class-level `with_advisory_lock!` idiom adopted here.
Keying on the period means entries for different periods never contend.

`reference` carries only a partial index, not a unique one, so the lock is what prevents
duplicate anchors under concurrent entry.

### Verified: anchor invoices do not pollute revenue

The anchor is `inbound` but `issued`, never `paid`. Every revenue path filters `inbound.paid`:

| Path | Filter |
|---|---|
| `InvoicesController#index` | `Commerce::Invoice.inbound.paid` |
| `Invoice.summary` (all 3 metrics) | `invoices.inbound.paid` |
| `Cashier#invoices_total` | `invoices.paid` |

A ₱0 anchor invoice therefore never reaches reported revenue.

**Accepted side effect:** `Invoice` has `before_create { self.cashier ||= Current.cashier }`,
so an anchor created during a web request attaches to whichever cashier the admin has open.
It cannot move `invoices_total` (paid-only), so this is accepted rather than suppressed.
`GuaranteeReconciliation` never hit this because it runs in a background job where
`Current.cashier` is nil.

## Services

Both in `app/domains/commerce/services/`, following `CommissionPayoutDispatch`'s
`ApplicationBase` + `Dry::Initializer` style.

### `Commerce::ManualCommissionEntry`

```ruby
option :provider
option :amount              # Money
option :earned_on           # Date
option :note, default: -> { nil }
```

Errors: `AmountInvalid` (non-positive), `EarnedOnInvalid` (blank or in the future),
`TenantMissing` (no `Organization.current`).

Zero-value money fields take their currency from `amount.currency`, so the entry cannot
disagree with itself:

```ruby
zero = Money.new(0, amount.currency)

Commerce::Commission.create!(
  recipient: provider, invoice: anchor_invoice,
  direction: :debit, manual: true, guarantee: false,
  base_amount: zero, commission_rate: 0,
  commission_amount: amount, tip_amount: zero,
  status: :pending, note:, earned_on:
)
```

### `Commerce::ManualCommissionCancellation`

```ruby
option :commission
```

Errors: `NotManual` (refuses to touch order-derived or guarantee commissions),
`AlreadyPaid` (`commission.paid_amount.positive?`).

Sets `status: :cancelled, cancelled_at: Time.current`. `cancelled_at` is written
**explicitly** — `Commerce::Commission` does not include `StampStatusAt`, so it is not
stamped automatically.

The `AlreadyPaid` guard also keeps `recalculate_payment_status!` from later overwriting
the cancelled status, since that method only runs for commissions with payouts.

### What happens to the anchor invoice on cancellation

Nothing — there is no cascade. `Invoice has_many :commissions` declares no `dependent:`
option, and cancellation only writes `status` and `cancelled_at` on the commission row.

Three consequences worth stating explicitly:

- **No outbound invoice is ever involved.** The `AlreadyPaid` guard means a cancellable
  commission has zero `CommissionPayout` rows, so no payout invoice exists to be left
  inconsistent. Cancellation cannot strand money that has already moved. This is the
  property that makes cancel-and-replace safe as a correction mechanism.
- **The anchor is shared**, one per `earned_on` period across all providers and entries,
  so cancelling a single commission normally leaves siblings still referencing it.
- **A fully-cancelled period leaves a dangling anchor**: an `inbound`, `issued`, ₱0 invoice
  with no `invoice_items` and no live commissions, having consumed one `INV-YYYY-NNNN` off
  the sequence. Bounded at one per period and invisible to every revenue path (all filter
  `inbound.paid`). Accepted, not cleaned up.

## The daily-guarantee fix

`GuaranteeReconciliation#day_earnings` currently sums:

```ruby
.where(recipient: provider, direction: :debit, guarantee: false)
.where(created_at: date.all_day)
```

An opening balance entered today is a debit, non-guarantee commission created today — so
old paper-ledger money would count as *today's* earnings and silently cancel that provider's
daily guarantee top-up. One-line fix:

```ruby
.where(recipient: provider, direction: :debit, guarantee: false, manual: false)
```

## API

```ruby
resources :providers, only: [...] do
  resources :commissions, only: [:create, :destroy], module: :providers
end
```

New `API::Providers::CommissionsController`. `destroy` **cancels**, it does not delete.

New `Commerce::CommissionPolicy < ApplicationPolicy`:

```ruby
def create?  = admin?
def destroy? = admin?
```

reusing `ApplicationPolicy#admin?` (`roles.set?(:admin) || roles.set?(:owner)`), the same
pattern as `Catalog::ServicePolicy`. Controller calls `authorize!`.

Error keys: `:amount_invalid`, `:earned_on_invalid`, `:commission_not_found`,
`:commission_not_manual`, `:commission_already_paid`, `:provider_not_found`.

`PayoutsController#unpaid_row` gains `manual`, `note`, and sources its date from
`earned_on || created_at.to_date`. **No changes to payout math.**

## Frontend

`/providers/:id/payouts` currently fetches `unpaid_commissions` but renders no list — it
passes them only into `PayOutDialog`. Showing entries so they can be cancelled means a new
list component, which is real scope beyond the dialog.

| File | Change |
|---|---|
| `Payouts/AddBalanceDialog.tsx` | New. Amount, note, earned-on. Mirrors `PayOutDialog` |
| `Payouts/ManualCommissionList.tsx` | New. Unpaid rows; cancel affordance on `manual` rows only |
| `Payouts/useCreateManualCommission.ts` | New. Mirrors `useCreatePayout` |
| `Payouts/useCancelManualCommission.ts` | New. Mirrors `useCreatePayout` |
| `pages/ProviderPayoutsPage.tsx` | "Add Balance" button beside "Pay Out"; mount list + dialog |

Both hooks invalidate the same keys `useCreatePayout` already does:
`["provider", id, "payouts"]` and `["provider", id, "earnings"]`.

## Testing

**RSpec**

- `spec/domains/commerce/services/manual_commission_entry_spec.rb` — creates a debit
  `manual` commission; anchor invoice reused across two entries in the same period; distinct
  anchors across periods; `AmountInvalid`, `EarnedOnInvalid`, `TenantMissing`.
- `spec/domains/commerce/services/manual_commission_cancellation_spec.rb` — cancels and
  stamps `cancelled_at`; `NotManual` for an order-derived commission; `AlreadyPaid` when a
  payout exists; the anchor invoice is **not** modified or destroyed by cancellation, and a
  sibling commission on the same anchor still counts toward `outstanding`.
- `spec/domains/commerce/services/guarantee_reconciliation_spec.rb` — **regression:** a
  manual entry created today does not suppress that provider's guarantee.
- `spec/requests/api/providers/commissions_spec.rb` — create and cancel happy paths, each
  error key, and rejection for a non-admin account.
- Integration: a manual commission is picked up by `CommissionPayoutDispatch` and paid out;
  a cancelled one is not.
- `spec/factories/commerce/commissions.rb` — add a `:manual` trait.

**Jest**

- `AddBalanceDialog` — validation, submit payload shape.
- `ManualCommissionList` — cancel shown only on manual rows.
- `useCreateManualCommission` / `useCancelManualCommission` — request shape, cache invalidation.

## Out of scope

- Bulk / CSV import.
- Credit-commission corrections and the payout-math changes they would require.
- Adding `authorize!` to the existing `PayoutsController#create`, which today has none.
  Flagged as a pre-existing gap, deliberately not fixed here.
- Suppressing cashier attachment on anchor invoices.
- Cleaning up anchor invoices left dangling when every commission on a period is cancelled.
- **Anchor invoices are visible to the AI tooling.** `ReAct::Tools::Query::Models::Invoices`
  (`backing Commerce::Invoice`) and `Analytics::Registry`'s `"invoices"` entry both expose
  `Commerce::Invoice` with no default scope, so `GUARANTEE-` and `MANUAL-` anchors are
  counted by questions like "how many invoices this week?" and appear under
  `group by status`. Pre-existing from the guarantee work; manual entry adds more of the
  same rows but introduces no new mechanism. Not addressed here.

  **Partially addressed:** those anchors previously rendered a *blank* recipient, because
  both projections read `recipient.try(:full_name)` and `Organization` has only `name`.
  Both now fall back to `try(:name)`, so anchor invoices identify their organization
  instead of showing empty. The visibility itself is still out of scope.

  Note that `API::Customers::InvoicesController` queries inbound invoices *unfiltered by
  status* but scopes `recipient: @customer`; anchors are recipient `Organization`, so they
  cannot leak into a customer's invoice list.
