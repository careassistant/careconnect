# Dashboard Page

**Date:** 2026-05-26

## Goal

Build the `/dashboards` page showing today's sessions and revenue summary cards plus a paginated, period-filtered recent invoices table.

---

## Layout

```
┌─────────────────────────────────────────────────────────┐
│  Dashboard                              [↻ Refresh]     │
├──────────────────────────┬──────────────────────────────┤
│  Sessions Today          │  Revenue Today               │
│  12 occurred             │  ₱15,000  today              │
│   3 cancelled · 20% ratio│  ₱12,000  7-day avg          │
│  45m avg duration        │  ↑ 25.0%  vs 7-day avg       │
│  7-day avg  10.0 ↑ 20.0% │  ₱13,500  same-weekday avg   │
│  Weekday avg 11.0 ↑  9.1%│  ↑ 11.1%  vs same weekday    │
├──────────────────────────┴──────────────────────────────┤
│  Recent Invoices                  [Last week ▾]         │
│  Receipt #  Customer     Total    Date       Status     │
│  ─────────────────────────────────────────────────────  │
│  INV-0042   Maria S.     ₱1,500   May 26     paid       │
│  INV-0041   Juan D.      ₱2,000   May 26     paid       │
│  ...                                                    │
│                    [ Load more ]                        │
└─────────────────────────────────────────────────────────┘
```

- Two stat cards side-by-side on desktop (`grid-cols-2`), stacked on mobile
- Period dropdown default: **Last week**
- Changing period resets pagination
- Manual refresh only (no polling)

---

## Backend Changes

### `Api::InvoicesController#index`

Update to replace the current today-only filter with period + cursor pagination:

**Params:**
- `period` — `week` (default) | `two_weeks` | `month` | `quarter`
- `per_page` — integer, default `10`, max `50`
- `before` — ISO8601 datetime cursor (created_at of last received record); omit for first page

**Period → date range:**

| period     | since             |
|------------|-------------------|
| week       | 7.days.ago        |
| two_weeks  | 14.days.ago       |
| month      | 30.days.ago       |
| quarter    | 90.days.ago       |

**Query:**
```ruby
Commerce::Invoice.inbound.paid
  .where(created_at: since..Time.current)
  .then { |s| params[:before] ? s.where(created_at: ...Time.parse(params[:before])) : s }
  .order(created_at: :desc)
  .limit(per_page)
```

**Response:** array of invoice hashes. Each entry is `invoice.to_string_hash_chat` merged with `"created_at" => invoice.created_at.iso8601`. The `created_at` field is required by the frontend for cursor derivation.

**Existing `show` and `create` actions are unchanged.**

---

## Frontend

### File Map

| Action | Path |
|--------|------|
| Modify | `app/frontend/App.tsx` |
| Create | `app/frontend/pages/DashboardPage.jsx` |
| Create | `app/frontend/features/Dashboard/SessionsStatCard.jsx` |
| Create | `app/frontend/features/Dashboard/RevenueStatCard.jsx` |
| Create | `app/frontend/features/Dashboard/RecentInvoicesTable.jsx` |
| Create | `app/frontend/features/Dashboard/useDashboard.js` |
| Create | `app/frontend/features/Dashboard/__tests__/SessionsStatCard.test.jsx` |
| Create | `app/frontend/features/Dashboard/__tests__/RevenueStatCard.test.jsx` |
| Create | `app/frontend/features/Dashboard/__tests__/RecentInvoicesTable.test.jsx` |

### `App.tsx`

Replace stub:
```tsx
// Before
<Route path="/dashboards" element={<div>Dashboard</div>} />

// After
<Route path="/dashboards" element={<DashboardPage />} />
```

---

### `useDashboard.js`

Three hooks. All use the same CSRF + credentials fetch pattern used across the app:

```js
function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content;
}

function apiFetch(url) {
  return fetch(url, {
    headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
    credentials: "same-origin",
  }).then((res) => {
    if (!res.ok) throw new Error(`${res.status}`);
    return res.json();
  });
}
```

**`useSessionsSummary()`** — `useQuery` on `["dashboard", "sessions-summary"]`, fetches `GET /api/sessions/summary`.

**`useInvoicesSummary()`** — `useQuery` on `["dashboard", "invoices-summary"]`, fetches `GET /api/invoices/summary`.

**`useRecentInvoices(period)`** — `useInfiniteQuery` on `["dashboard", "invoices", period]`:
- `queryFn`: fetches `/api/invoices?period={period}&per_page=10` (first page) or adds `&before={cursor}` (subsequent pages)
- `getNextPageParam`: last item's `created_at` from the last page; `undefined` when page length < 10 (exhausted)
- `initialPageParam`: `null`

Changing `period` produces a new query key, so React Query re-fetches automatically and discards prior pages.

---

### `DashboardPage.jsx`

```jsx
export function DashboardPage() {
  const [period, setPeriod] = useState("week");

  return (
    <div className="mx-auto max-w-5xl px-4 py-8 space-y-6">
      <div className="flex items-center justify-between">
        <Heading>Dashboard</Heading>
        <Button onClick={() => { /* refetch all */ }}>↻ Refresh</Button>
      </div>
      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
        <SessionsStatCard />
        <RevenueStatCard />
      </div>
      <RecentInvoicesTable period={period} onPeriodChange={setPeriod} />
    </div>
  );
}
```

Refresh calls `queryClient.invalidateQueries({ queryKey: ["dashboard"] })` to refetch all three queries.

---

### `SessionsStatCard.jsx`

Calls `useSessionsSummary()`. Renders:

| Field | Source key |
|-------|-----------|
| Occurred count | `today_occurred` |
| Cancelled count | `today_cancelled` |
| Cancellation ratio | `cancellation_ratio` (null → `–`) |
| Avg duration | `avg_duration_seconds` → formatted as `Xh Ym` or `Ym` |
| 7-day avg | `trailing_7day_avg_occurred` |
| 7-day delta | `trailing_7day_occurred_delta_pct` |
| Weekday avg | `same_weekday_4week_avg_occurred` |
| Weekday delta | `same_weekday_4week_occurred_delta_pct` |

Delta display: `↑ 25.0%` (green) / `↓ 10.0%` (red) / `–` (grey) when `null` or `0`.

**Loading / error border states** (applied to the card's outer container `div`):
- Loading (`isLoading`): `animate-spin-border-success-shimmering` — continuously spinning green shimmer border
- Error (`isError`): `animate-spin-border-red-shimmering` — continuously spinning red shimmer border (already exists)
- Loaded: plain card border (`cc-input-pill` or equivalent)

Error state also renders a small "Failed to load sessions · Retry" message inside the card. Retry calls `refetch()`.

---

### `RevenueStatCard.jsx`

Calls `useInvoicesSummary()`. Renders:

| Field | Source key |
|-------|-----------|
| Today revenue | `today_revenue` → `formatMoney(...)` |
| 7-day avg | `trailing_7day_avg` → `formatMoney(...)` |
| 7-day delta | `trailing_7day_delta_pct` |
| Same-weekday avg | `same_weekday_4week_avg` → `formatMoney(...)` |
| Same-weekday delta | `same_weekday_4week_delta_pct` |

Uses existing `formatMoney` from `@/features/Chat/moneyUtils.js`.

Loading / error border states: same pattern as `SessionsStatCard`.

---

### `RecentInvoicesTable.jsx`

Props: `period`, `onPeriodChange`.

Calls `useRecentInvoices(period)`.

**Period dropdown** (Catalyst `Select` or `Listbox`):

| Label | Value |
|-------|-------|
| Last week | `week` |
| Last two weeks | `two_weeks` |
| Last month | `month` |
| Last quarter | `quarter` |

**Table columns** (Catalyst `Table`):

| Column | Source field |
|--------|-------------|
| Receipt # | `receipt_number` |
| Customer | `recipient.full_name` (or `recipient.name`) |
| Total | `total` → `formatMoney(total)` |
| Date | `created_at` → formatted `MMM D` |
| Status | `status` → badge |

**Pagination:**
- All pages flattened: `data.pages.flatMap(p => p)`
- "Load more" button below table — visible when `hasNextPage`, shows spinner when `isFetchingNextPage`, hidden when exhausted
- `fetchNextPage()` called on click

**Loading / error border states** (applied to the table's outer container `div`):
- Initial load (`isLoading`): `animate-spin-border-success-shimmering` on the container; 5 skeleton rows inside at full column widths
- Error on initial load: `animate-spin-border-red-shimmering` on the container + "Failed to load invoices · Retry" message inside
- Next-page loading: "Load more" button shows spinner; table rows remain visible; no border change
- Empty state: no border animation; "No invoices found for this period" inside

---

## New CSS Class: `animate-spin-border-success-shimmering`

Add to `app/frontend/styles/tailwind.css` alongside the existing `animate-spin-border-red-shimmering`. Same `spin-border` keyframe, same structure — uses `--cc-accent` (green) as the bright conic-gradient spot and `rgb(110 231 183)` as the highlight:

```css
.animate-spin-border-success-shimmering {
  border: 1px solid transparent;
  background:
    linear-gradient(var(--cc-input-bg), var(--cc-input-bg)) padding-box,
    conic-gradient(
      from var(--border-angle),
      rgb(228 228 231) 0%,
      rgb(228 228 231) 70%,
      var(--cc-accent) 85%,
      rgb(110 231 183) 92%,
      rgb(228 228 231) 100%
    ) border-box;
  animation: spin-border 3s linear infinite;
}

.dark .animate-spin-border-success-shimmering {
  background:
    linear-gradient(var(--cc-input-bg), var(--cc-input-bg)) padding-box,
    conic-gradient(
      from var(--border-angle),
      rgb(63 63 70) 0%,
      rgb(63 63 70) 70%,
      var(--cc-accent) 85%,
      rgb(110 231 183) 92%,
      rgb(63 63 70) 100%
    ) border-box;
}
```

---

## Delta Arrow Helper

Shared utility used by both stat cards:

```js
// positive → green ↑, negative → red ↓, null/0 → grey –
export function DeltaBadge({ value }) {
  if (value == null) return <span className="text-zinc-400">–</span>;
  if (value > 0) return <span className="text-green-600">↑ {value}%</span>;
  if (value < 0) return <span className="text-red-600">↓ {Math.abs(value)}%</span>;
  return <span className="text-zinc-400">– 0%</span>;
}
```

Location: `app/frontend/features/Dashboard/DeltaBadge.jsx`

---

## Testing

**`SessionsStatCard.test.jsx`**
- Renders correct values from mock summary data
- Shows `–` for null `cancellation_ratio` and null deltas
- Shows `↑` in green for positive delta, `↓` in red for negative
- Shows skeleton while loading
- Shows error message + Retry button on fetch failure

**`RevenueStatCard.test.jsx`**
- Renders `formatMoney` output for revenue and avg fields
- Shows `–` for null deltas
- Shows skeleton while loading
- Shows error + Retry on failure

**`RecentInvoicesTable.test.jsx`**
- Renders table rows from first page of mock data
- "Load more" button present when `hasNextPage: true`
- "Load more" button absent when page length < 10 (exhausted)
- Changing period dropdown triggers new fetch (query key change)
- Shows skeleton rows on initial load
- Shows spinner on "Load more" during `isFetchingNextPage`
- Shows empty state when no invoices returned

---

## Add Files to the spec

| File | Type |
|------|------|
| `app/frontend/pages/DashboardPage.jsx` | New |
| `app/frontend/features/Dashboard/SessionsStatCard.jsx` | New |
| `app/frontend/features/Dashboard/RevenueStatCard.jsx` | New |
| `app/frontend/features/Dashboard/RecentInvoicesTable.jsx` | New |
| `app/frontend/features/Dashboard/DeltaBadge.jsx` | New |
| `app/frontend/features/Dashboard/useDashboard.js` | New |
| `app/frontend/features/Dashboard/__tests__/SessionsStatCard.test.jsx` | New |
| `app/frontend/features/Dashboard/__tests__/RevenueStatCard.test.jsx` | New |
| `app/frontend/features/Dashboard/__tests__/RecentInvoicesTable.test.jsx` | New |
| `app/frontend/App.tsx` | Modify |
| `app/controllers/api/invoices_controller.rb` | Modify |
| `app/frontend/styles/tailwind.css` | Modify — add `animate-spin-border-success-shimmering` |
