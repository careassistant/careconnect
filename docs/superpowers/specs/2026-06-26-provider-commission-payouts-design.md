# Provider Commission Payouts — Design

**Date:** 2026-06-26
**Status:** Approved (design)
**Domain:** Commerce + Provider (back-office)

## Goal

Give back-office staff a dedicated page to see a provider's total commission position
(earned / paid out / outstanding), pay out a **custom amount** that is allocated
oldest-first across unpaid commissions, and browse past payouts with a drill-in detail
view. The existing `ProviderDashboardPage` is left untouched.

## Context

The Commerce backend already models payouts but exposes no API for them:

- `Commerce::Commission` — per-order provider earning (`direction: :debit`), with
  `total_payout_amount` (commission + tips), `paid_amount`, `remaining_amount`, and
  `status` (`pending` / `approved` / `partially_paid` / `paid` / `cancelled`). It reuses
  `InvoiceIssuance` to issue outbound payout invoices and exposes `recalculate_payment_status!`.
- `Commerce::CommissionPayout` — allocation record linking one `Commission` to one outbound
  `Invoice` with an `amount`. Validates `amount > 0` and `amount <= commission.remaining_amount`
  (`amount_does_not_exceed_remaining`), and on `after_create` calls
  `commission.recalculate_payment_status!`.
- `Commerce::Invoice#payout_invoice?` (`outbound?` + recipient is a `Provider::Profile`).
  On `:paid`, `Invoice#on_paid` → `settle_commissions!` recalculates every settled
  commission's status.

The frontend already has a back-office provider area: `ProviderDashboardPage`
(`/providers/:id`), `useProviderEarnings` (React Query + `apiFetch`), `StatCard` styling,
and the Catalyst component library (`dialog`, `table`, `badge`, `input`, `select`,
`button`, `description-list`, `divider`, `alert`).

Money is serialized as `{ cents, currency_iso }` (the existing `MoneyValue` type), produced
by `Money#to_hash`.

## Decisions

- **Payout model:** staff enters a **custom amount**, allocated **oldest-first** across the
  provider's unpaid commissions (the last allocation may be partial).
- **Placement:** a **dedicated page** at `/providers/:id/payouts` holding the summary,
  the Pay Out action, and the payout history. Dashboard untouched (no link added for now).
- **Pay Out action:** a **Catalyst `Dialog` (modal)**.
- **Payout detail:** a **dedicated view** (not the generic invoice view) listing the
  settled commissions.
- **Payment:** **cash, immediate paid**. A payment-method selector is present but only
  **cash** is enabled (others rendered disabled for future use).
- Use Catalyst components where appropriate; extend rather than rebuild.

## UI

### Payouts page — `/providers/:id/payouts`

```
‹ Back to dashboard

Jane Doe                                              [  Pay Out  ]
P-ABC · Commission payouts

┌ Total earned ┐  ┌ Paid out ────┐  ┌ Outstanding ───────────────┐
│ ₱12,450.00   │  │ ₱9,000.00    │  │ ₱3,450.00                  │
│ 142 commiss. │  │ 8 payouts    │  │ 23 unpaid · oldest Jun 02  │
└──────────────┘  └──────────────┘  └────────────────────────────┘

Payout history
Date     Receipt     Amount      Settled      Status
Jun 24   INV-0142    ₱1,500.00   6 commiss.   ● Paid       ›
Jun 17   INV-0131    ₱1,500.00   5 commiss.   ● Paid       ›
Jun 10   INV-0119    ₱2,000.00   9 commiss.   ◐ Partial    ›
…
                                            [ Load more ]
```

- Three summary cards reuse the `StatCard` look from `ProviderEarningsCards`.
  **Outstanding** = `Σ remaining_amount` of non-cancelled commissions with
  `remaining_amount > 0` — the actionable figure.
- History rows are this provider's past **outbound payout invoices**, each showing the
  number of settled commissions and the invoice status. `›` navigates to the detail view.
- Pay Out button is **disabled when outstanding is zero**.

### Pay Out modal (Catalyst `Dialog`)

```
Pay out commission                          ✕
──────────────────────────────────────────────
Outstanding          ₱3,450.00

Amount to pay
[ ₱ 3,450.00 ]   [ Pay full outstanding ]

Payment method
[ Cash ▾ ]   (Cash enabled; others disabled)

Allocated oldest-first:
 • C-901  Jun 02   ₱500.00  full
 • C-905  Jun 03   ₱500.00  full
 • C-912  Jun 04   ₱450.00  partial
 …
──────────────────────────────────────────────
                    [ Cancel ]   [ Confirm ]
```

- Amount is capped at outstanding; "Pay full outstanding" fills it.
- A **live allocation preview** (computed client-side from the unpaid-commission list, or
  echoed by a server preview) shows which commissions the amount will cover oldest-first,
  with the final one possibly partial.
- Confirm → `POST` → on success the modal closes and the page refetches.

### Payout detail — `/providers/:id/payouts/:receipt`

```
‹ Back to payouts

Payout INV-0142                                  ● Paid
Jane Doe · P-ABC · Jun 24, 2026

Amount  ₱1,500.00     Method  Cash     Settled  6 commissions   (description-list)

Settled commissions
Commission    Earned      Allocated     Coverage
C-901 Jun 02  ₱500.00     ₱500.00       Full
C-905 Jun 03  ₱500.00     ₱500.00       Full
C-912 Jun 04  ₱500.00     ₱450.00       ◐ Partial
```

Settled commissions are derived from `invoice.commission_payouts` (each carries its
`commission` and allocated `amount`); coverage is `full` when allocated == commission's
`total_payout_amount`, else `partial`.

## Backend

### Routes

Nested under the existing `providers` resource in `config/routes/api.rb`:

```ruby
resources :payouts, only: [:index, :create, :show], module: :providers
```

Yielding:

| Verb   | Path                                  | Action  |
|--------|---------------------------------------|---------|
| GET    | `/api/providers/:provider_id/payouts` | index   |
| POST   | `/api/providers/:provider_id/payouts` | create  |
| GET    | `/api/providers/:provider_id/payouts/:id` | show |

`:id` for `show` is the invoice hashid (consistent with `InvoicesController#show`).

### Controller — `API::Providers::PayoutsController`

Mirrors `API::Providers::EarningsController` style (find provider, `render_error(:provider_not_found, :not_found)` on miss).

- **`index`** → `{ summary: {...}, payouts: [...] }`.
  - `summary`: `total_earned`, `paid_out`, `outstanding` (each a `MoneyValue`) plus
    counts (`commissions_count`, `payouts_count`, `unpaid_count`, `oldest_unpaid_date`).
  - `payouts`: this provider's outbound invoices, newest-first, paginated with the same
    cursor/`per_page` approach as `InvoicesController#index`. Each row:
    `{ receipt, date, amount, settled_count, status }`.
- **`create`** → delegates to `Commerce::CommissionPayoutDispatch`. Params:
  `{ amount_cents:, payment: { method: } }`. Returns the created payout invoice serialized
  like `show`, status `:created`. Maps service errors to `422` with the existing
  `render_error` shape.
- **`show`** → finds the outbound invoice by hashid scoped to the provider; returns
  `{ receipt, date, amount, method, status, settled: [ { commission_code, earned,
  allocated, coverage } ] }`. `provider`-scope guard so one provider's payout id can't
  be read under another.

A serialization helper computes the summary aggregates (reuse `Money#to_hash` →
`{ cents, currency_iso }`).

### Service — `Commerce::CommissionPayoutDispatch`

`ApplicationBase` service (`option :provider`, `option :amount`, `option :payment_method`).
Single transaction:

1. **Guard**: `amount` must be `> 0` and `<= outstanding`; raise a typed error otherwise
   (`AmountInvalid` / `AmountExceedsOutstanding`).
2. **Allocate**: load unpaid commissions (non-cancelled, `remaining_amount > 0`) ordered by
   `created_at ASC`; greedily assign `min(remaining_amount, amount_left)` to each until the
   amount is exhausted.
3. **Invoice**: create one **outbound** `Commerce::Invoice` to the provider (recipient =
   provider). Build a `:commission`-kind invoice item totaling the payout amount; set
   `subtotal`/`total`; `issued!`.
4. **Allocate records**: create a `Commerce::CommissionPayout` per allocation
   (`commission`, `invoice`, `amount`). The model's `amount_does_not_exceed_remaining`
   validation guards each; `after_create` recalculates each commission's status.
5. **Pay**: record a cash payment in full (`invoice.payments.in_full_cash!` /
   `cash!`), flipping the invoice to `:paid` → `Invoice#on_paid` → `settle_commissions!`.

Returns the paid invoice. Only `:cash` is accepted in this iteration; any other method →
`PaymentMethodUnsupported` (422). The dispatch is the single source of truth for the
oldest-first allocation rule (the client preview is advisory only).

### Error states

| Condition                         | Result                                            |
|-----------------------------------|---------------------------------------------------|
| amount ≤ 0 or > outstanding       | 422, inline error in the modal                    |
| nothing outstanding               | Pay Out button disabled (no request)              |
| unsupported payment method        | 422 (`payment_method_unsupported`)                |
| concurrent over-allocation        | `CommissionPayout` validation → rollback → 422    |
| provider not found / wrong scope  | 404                                               |

## Frontend

New folder `app/frontend/features/Provider/Payouts/`:

- `useProviderPayouts.ts` — React Query hook (`["provider", id, "payouts"]`) →
  `GET /api/providers/:id/payouts`; types `ProviderPayouts`, `PayoutRow`, reusing `MoneyValue`.
- `usePayoutDetail.ts` — `GET /api/providers/:id/payouts/:receipt`.
- `useCreatePayout.ts` — mutation `POST`; on success invalidates `payouts` **and**
  `earnings` query keys.
- `ProviderPayoutsSummary.tsx` — the three `StatCard`s (extract/share with
  `ProviderEarningsCards`' `StatCard` if clean, else duplicate the small component).
- `ProviderPayoutsHistory.tsx` — Catalyst `Table` of payout rows + Load more.
- `PayOutDialog.tsx` — Catalyst `Dialog` with amount `Input`, method `Select`
  (cash enabled, others disabled), allocation preview, Confirm wired to `useCreatePayout`.
- `PayoutDetail` — settled-commissions `Table` + `DescriptionList` header.

New pages + routes in `app/frontend/App.tsx`:

- `/providers/:id/payouts` → `ProviderPayoutsPage`
- `/providers/:id/payouts/:receipt` → `ProviderPayoutDetailPage`

## Testing

- **Service** (`Commerce::CommissionPayoutDispatch`): oldest-first allocation, partial last
  allocation, full-outstanding payout, amount > outstanding rejected, amount ≤ 0 rejected,
  non-cash rejected, commissions settle to `paid`/`partially_paid`, idempotent-safe under the
  per-payout validation. RSpec + FactoryBot, `acme-test-01` tenant.
- **Controller** request specs: index summary + pagination, create happy path + 422s, show
  scoping (404 cross-provider).
- **Frontend** (Jest + RTL): summary renders money, Pay Out disabled when outstanding zero,
  modal amount cap + "pay full", confirm fires mutation, history + detail render. Manual CJS
  mocks per project conventions.

## Out of scope

- Provider self-service payout (this is back-office only).
- Non-cash payment methods (selector present, disabled).
- Editing/voiding a completed payout.
- Any change to `ProviderDashboardPage` (no link added yet).
- The daily commission guarantee feature (separate plan).
