# Catalog Service/Product Show Page — Design

**Date:** 2026-07-19
**Status:** Approved
**Audience:** Admin/owner-facing only

## Goal

Add a show (detail) page for catalog services and products so admins/owners can
see full item details, sales performance, and which providers attend/sell the
item most.

## Routes & Navigation

- Frontend routes: `/catalogs/services/:id` and `/catalogs/products/:id`,
  rendered by a single `CatalogShowPage` component (mirrors how `CatalogPage`
  handles both tabs via the URL).
- `CatalogList` item names become links to the show page, following the
  `CustomerList` pattern (accent-colored link with hover underline).
- Access is gated by `useIsAdmin()` (admin or owner role). Non-admins are
  redirected back to `/catalogs/services` — the page exposes commission and
  revenue data.

## Backend

### Show payload addition

The existing `GET /api/catalog/services/:id` and `GET /api/catalog/products/:id`
payloads gain one field:

- `max_commission_amount_cents` — from the existing
  `Catalog::Service#max_commission_amount` / `Catalog::Product#max_commission_amount`
  (`price * max_commission_rate / 100`), expressed in cents.

### New report endpoints

- `GET /api/catalog/services/:id/report?days=7|30|90`
- `GET /api/catalog/products/:id/report?days=7|30|90`

Response shape:

```json
{
  "days": 30,
  "orders_count": 12,
  "revenue_cents": 720000,
  "last_ordered_at": "2026-07-15",
  "attendant_frequency": [
    { "name": "Maria Cruz", "count": 7 },
    { "name": "Jose Reyes", "count": 3 },
    { "name": "Unassigned", "count": 2 }
  ]
}
```

Semantics:

- Base query: `Commerce::OrderItem` where `catalog_item` is the record, joined
  to its `Commerce::Order`.
- **Completed orders only** (`status: completed`, `completed_at` within the
  window). This matches when the commission chain fires — cancelled, refunded,
  and draft orders are excluded.
- Window: `completed_at >= days.days.ago`. `days` is validated against the
  whitelist `[7, 30, 90]`; invalid or missing values fall back to 30.
- `attendant_frequency`: grouped by `order.attendant` (polymorphic, points at
  the provider who serviced the order), sorted by count descending. Orders with
  no attendant are bucketed as `"Unassigned"` so bar counts reconcile with
  `orders_count`.
- `orders_count` counts distinct orders (not order items).
- `revenue_cents` sums the order items' `amount_cents` for this catalog item
  within the window.
- `last_ordered_at` is the most recent `completed_at` within the window, or
  `null`.
- `days` echoes the effective window after whitelist fallback, so the client
  can confirm what window the numbers describe.
- Product semantics note: `attendant` lives on the order, not the item, so for
  products the chart reads as **seller attribution** — which provider's orders
  most often include this product. This matches commission attribution and is
  the intended meaning.
- Authorization: same admin/owner `authorize!` treatment as the existing
  write actions.

## Frontend Layout (top → bottom)

1. **Header** — item name + status badge; code (and SKU for products) in
   muted mono; Edit button (links to existing edit route).
2. **Details card** — formatted ₱ price, description (with "No description"
   empty state), commission rate, max commission rate, and computed max
   commission amount in ₱.
3. **Stat tiles** — times ordered, revenue (₱), last ordered date. Driven by
   the report endpoint and the selected window.
4. **Provider frequency chart** — horizontal bar chart (recharts, following
   `ProviderEarningsChart` conventions) of attendant counts, including the
   Unassigned bucket. Above it, a **7 / 30 / 90-day pill mini-filter** using
   the same pill style as the catalog tabs (`--cc-accent` active state).
   The filter drives both the chart and the stat tiles so they always agree.
   Default window: 30 days.
5. **Footer** — muted created/updated timestamps.

Data fetching via two new hooks in `useCatalog.ts`:
`useCatalogService(id)` / `useCatalogProduct(id)` (already exist) plus
`useCatalogServiceReport(id, days)` / `useCatalogProductReport(id, days)`.

## Out of Scope (deferred)

- Units-sold-over-time trend chart for products.
- Audit trail / change history section.
- Recent orders list linking to individual orders.

## Testing

- **RSpec** (report endpoints, both types): window filtering (7/30/90 +
  invalid fallback), completed-only filtering, Unassigned bucketing, distinct
  order counting, revenue summing, admin/owner authorization, 404 handling.
- **Jest** (`CatalogShowPage`): renders details/commission info, stat tiles
  reflect report data, pill filter switches the window (query refires),
  chart receives attendant frequency data, non-admin redirect.
