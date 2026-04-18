# Checkout Orders Fetch Design

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Wire `OrderCheckoutPanel` to fetch its orders directly from `GET /api/orders?ids=…` instead of reading from the `CareAppContext`, then sync the result back into the context.

**Architecture:** The panel becomes the authoritative data source for its own orders on mount. The context is updated as a side-effect so the rest of the app (e.g. `CheckingOutOrdersDropup`) stays in sync. `updateCollection` is extracted from `Chat.jsx` into `CareAppContext.jsx` so both callers share the same merge logic.

**Tech Stack:** React, `@tanstack/react-query` v5, Immutable.js List, Rails `Api::OrdersController`

---

## Section 1 — Backend

### Route

```
GET /api/orders?ids=O1AB2,O3CD4
```

Existing route declaration is unchanged (`resources :orders, only: [:index, :destroy]`).

### Controller change — `Api::OrdersController#index`

Accept an optional `ids` query param. Split on commas, decode via `find_by_hashid`, intersect with `checking_out`. Fall back to all checking-out orders when `ids` is absent (preserves existing behaviour for any other callers).

```ruby
def index
  orders = if params[:ids].present?
    ids    = params[:ids].split(",")
    scoped = Commerce::Order.find_by_hashid(ids)
    Commerce::Order.checking_out.where(id: Array(scoped).map(&:id))
  else
    Commerce::Order.checking_out
  end
  render json: orders.map(&:to_string_hash_chat)
end
```

### Error handling

| Condition | Behaviour |
|---|---|
| `ids` blank | Returns all `checking_out` orders (unchanged) |
| Any hashid undecodable / not found | Silently excluded — `find_by_hashid` raises on a single miss but returns partial results for arrays; wrap in `Array()` and filter nil |
| Order exists but not `checking_out` | Excluded by the `.checking_out` scope |

---

## Section 2 — Frontend

### `CareAppContext.jsx` — export `updateCollection`

Move the private `updateCollection` function out of `Chat.jsx` and export it from `CareAppContext.jsx`. `Chat.jsx` imports it from there.

```js
// CareAppContext.jsx
export function updateCollection(collection) {
  return (existing) => {
    const incomingById = Object.fromEntries(collection.map(c => [c.id, c]))
    const updated      = existing.map(c => incomingById[c.id] ?? c)
    const existingIds  = new Set(existing.map(c => c.id).toArray())
    const brandNew     = collection.filter(c => !existingIds.has(c.id))
    return updated.concat(brandNew)
  }
}
```

### `OrderCheckoutPanel/index.jsx` — fetch + sync

**Fetch function** (module-level, same pattern as `InvoicePanel`):

```js
async function fetchOrders(ids) {
  const res = await fetch(`/api/orders?ids=${encodeURIComponent(ids)}`, {
    headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
    credentials: "same-origin",
  })
  if (!res.ok) throw new Error(`Failed to load orders: ${res.status}`)
  return res.json()
}
```

**Hook usage** inside `OrderCheckoutPanel`:

```js
const { setOrders } = useCareApp()             // drop `orders` read

const { data: checkoutOrders = [], isLoading, isError } = useQuery({
  queryKey: ["orders", orderIds],
  queryFn:  () => fetchOrders(orderIds),
  enabled:  !!orderIds,
})

useEffect(() => {
  if (checkoutOrders.length > 0) setOrders(updateCollection(checkoutOrders))
}, [checkoutOrders])
```

`queryKey` includes `orderIds` so each distinct checkout URL triggers a fresh fetch.

**Replace** `checkoutOrders` derivation — no client-side filter needed any more since the API returns exactly the requested IDs:

```js
// before
const checkoutOrders = orders.filter(o => ids.has(o.id)).toArray()

// after  — data from useQuery, already an array
```

`grandTotalCents` and `currencyIso` are computed from `checkoutOrders` as before.

Existing mutations (`removeItem`, `doCancel`) are unchanged — they already update the context via `setOrders`.

### Loading state

Follows the exact same skeleton as `InvoicePanel`:

```jsx
if (isLoading) {
  return (
    <div className="flex flex-col h-full">
      <div className="flex flex-col flex-1 min-h-0 rounded-2xl bg-white/95 dark:bg-zinc-800/95
                      backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 overflow-hidden">
        <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60
                        flex items-center justify-between flex-shrink-0">
          <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">
            Checkout
          </span>
          <button type="button" onClick={() => navigate("/")}
                  className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
                  aria-label="Close checkout">×</button>
        </div>
        <div className="flex-1 flex items-center justify-center">
          <p className="text-xs text-zinc-400 dark:text-zinc-500">Loading orders…</p>
        </div>
      </div>
    </div>
  )
}
```

Error state uses the same chrome, with "Failed to load orders." and the close `×` button still functional.

---

## Section 3 — Testing

### Backend — `spec/requests/api/orders_spec.rb`

Add to existing `GET /api/orders` describe block:

- returns only the requested orders when `ids` param is provided
- excludes orders not in `ids` even if they are `checking_out`
- excludes orders in `ids` that are not `checking_out`
- returns all `checking_out` orders when `ids` is absent (existing behaviour preserved)

### Frontend — `spec/features/Chat/OrderCheckoutPanel/__tests__/index.test.jsx`

- renders loading state while fetch is in flight
- renders order rows after successful fetch
- calls `setOrders` with merged result after fetch resolves
- renders error state when fetch fails
- does not call `setOrders` when data is empty
