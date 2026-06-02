# Provider Dashboard & Earnings UI — Design

**Date:** 2026-06-02
**Branch:** `provider-dashboard-earnings-ui`

---

## Overview

Add a per-provider earnings dashboard at `/providers/:id`. The page shows session, order, invoice, and commission stats for a configurable period (today / week / month), plus a combined bar+line chart of daily activity. The provider list links to this page; the edit form remains at `/providers/:id/edit` (already routed).

---

## Backend

### New Route

Add a `member` route on `providers`:

```ruby
resources :providers, only: [...] do
  member { get :earnings }
  resources :working_hours, only: [...], module: :providers
end
```

Endpoint: `GET /api/providers/:id/earnings?period=today|week|month`

### New Controller

`app/controllers/api/providers/earnings_controller.rb`

- Inherits `API::BaseController`
- Finds provider by `params[:id]`
- Resolves period → date range
- Instantiates `Provider::EarningsReport` and renders JSON

### New Service

`app/domains/provider/services/earnings_report.rb` — `Provider::EarningsReport`

Accepts `provider:` and `date_range:` (a Range of Times). Computes:

| Section | Query |
|---------|-------|
| `sessions.count` | `provider.events.status_occured.where(list_date: date_range)` |
| `sessions.avg_duration_seconds` | avg of `ends_at - starts_at` for occurred events |
| `orders.count` / `orders.total` / `orders.avg` | `Commerce::Order.completed.where(attendant: provider, created_at: date_range)` |
| `invoices.count` / `invoices.total` / `invoices.avg` | `Commerce::Invoice.paid.inbound.where(id: provider_order_invoice_ids, created_at: date_range)` |
| `commissions.total` / `commissions.avg` | `Commerce::Commission.debit.where(recipient: provider, created_at: date_range)` |
| `daily[]` | Group by `list_date` / `created_at::date` → sessions count + orders count + commission cents |

**Period mapping:**
- `today` → `Date.current.all_day`
- `week` → `7.days.ago.beginning_of_day..Time.current`
- `month` → `30.days.ago.beginning_of_day..Time.current`

### Response Shape

```json
{
  "sessions": {
    "count": 12,
    "avg_duration_seconds": 3420
  },
  "orders": {
    "count": 12,
    "total": { "fractional": 1200000, "currency": "PHP" },
    "avg": { "fractional": 100000, "currency": "PHP" }
  },
  "invoices": {
    "count": 10,
    "total": { "fractional": 1100000, "currency": "PHP" },
    "avg": { "fractional": 110000, "currency": "PHP" }
  },
  "commissions": {
    "count": 10,
    "total": { "fractional": 440000, "currency": "PHP" },
    "avg": { "fractional": 44000, "currency": "PHP" }
  },
  "daily": [
    { "date": "2026-05-27", "sessions": 2, "orders": 2, "commission_cents": 88000 },
    { "date": "2026-05-28", "sessions": 3, "orders": 3, "commission_cents": 132000 }
  ]
}
```

---

## Frontend

### New Dependency

Add `recharts` for the `ComposedChart`.

### New Route

In `App.tsx`:
```tsx
<Route path="/providers/:id" element={<ProviderDashboardPage />} />
```

### New Files

```
app/frontend/
  pages/
    ProviderDashboardPage.tsx
  features/Provider/
    Earnings/
      useProviderEarnings.ts
      ProviderEarningsStat.tsx
      ProviderEarningsCards.tsx
      ProviderEarningsChart.tsx
```

### Layout

```
┌─ Provider Name (P-ABC) ──────────── [Edit] [Working Hours] ─┐
│  Period: [Today] [Week] [Month]                              │
│                                                              │
│  ┌─ Sessions ─┐  ┌─ Orders ──┐  ┌─ Invoices ┐  ┌─Commissions┐
│  │ 12 sessions│  │ 12 orders │  │ 10 invoices│  │ ₱4,400    │
│  │ avg 57m    │  │ ₱12,000   │  │ ₱11,000   │  │ avg ₱440  │
│  │            │  │ avg ₱1,000│  │ avg ₱1,100│  │           │
│  └────────────┘  └───────────┘  └───────────┘  └───────────┘
│                                                              │
│  ┌─ Daily breakdown ────────────────────────────────────────┐
│  │  ComposedChart: Bar(sessions) + Bar(orders) + Line(commission) │
│  └──────────────────────────────────────────────────────────┘
└──────────────────────────────────────────────────────────────┘
```

### Component Responsibilities

- **`useProviderEarnings(id, period)`** — fetches `/api/providers/:id/earnings?period=...`, returns `{ data, isLoading, isError }`. Re-fetches on period change.
- **`ProviderEarningsCards`** — 4-column responsive grid of stat cards (sessions, orders, invoices, commissions). Each card shows count + total/avg.
- **`ProviderEarningsChart`** — recharts `ComposedChart` with `Bar` for sessions and orders (left Y axis) and `Line` for commission in currency (right Y axis). Uses `daily[]` array from the API.
- **`ProviderDashboardPage`** — fetches provider detail (existing `/api/providers/:id`), renders header with name/code + action links, period toggle, then `ProviderEarningsCards` + `ProviderEarningsChart`.

### Existing File Updates

- `app/frontend/features/Provider/ProviderList.tsx` — update row links from no-link to `href="/providers/{provider.id}"`.
- `app/frontend/App.tsx` — add the `/providers/:id` route.
- `config/routes/api.rb` — add `member { get :earnings }` to providers.

---

## Testing

### RSpec

- `spec/services/provider/earnings_report_spec.rb` — unit tests for each section of the report (sessions, orders, invoices, commissions, daily breakdown) across all three periods.
- `spec/requests/api/providers/earnings_spec.rb` — request spec verifying the endpoint returns correct shape and respects period param.

### Jest

- `features/Provider/Earnings/__tests__/ProviderEarningsCards.test.tsx` — renders correct values from mock data.
- `features/Provider/Earnings/__tests__/ProviderEarningsChart.test.tsx` — renders without errors with mock daily data.
- `pages/__tests__/ProviderDashboardPage.test.tsx` — loading/error/success states.
