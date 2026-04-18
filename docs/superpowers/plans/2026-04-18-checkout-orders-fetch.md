# Checkout Orders Fetch Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Wire `OrderCheckoutPanel` to fetch its specific orders from `GET /api/orders?ids=…` on mount, replace the context read with `useQuery`, and sync the result back into `CareAppContext` via `setOrders`.

**Architecture:** The controller gains an optional `ids` query param (comma-separated hashids) that scopes the result to those specific orders while still enforcing the `checking_out` status. On the frontend, `updateCollection` moves from a private function in `Chat.jsx` to an exported utility in `CareAppContext.jsx` so both the chat channel handler and the checkout panel share the same merge logic. `OrderCheckoutPanel` uses `useQuery` for the fetch, renders a loading skeleton while waiting, and syncs fetched orders into context via `useEffect`.

**Tech Stack:** Rails `Api::OrdersController`, React, `@tanstack/react-query` v5, Immutable.js List, Jest + React Testing Library

---

## File Map

| File | Change |
|---|---|
| `app/controllers/api/orders_controller.rb` | Add optional `ids` param filtering |
| `spec/requests/api/orders_spec.rb` | New examples for `ids` param behaviour |
| `app/frontend/features/Chat/CareAppContext.jsx` | Export `updateCollection` |
| `app/frontend/features/Chat/index.jsx` | Import `updateCollection` from `CareAppContext` instead of defining it locally |
| `app/frontend/features/Chat/__tests__/CareAppContext.test.jsx` | Tests for `updateCollection` |
| `app/frontend/features/Chat/OrderCheckoutPanel/index.jsx` | Replace context read with `useQuery`; add `fetchOrders`, loading/error states, `useEffect` context sync |
| `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/index.test.jsx` | Rewrite render helper to mock `fetch`; add loading/error tests; adapt existing tests for async resolution |

---

## Task 1: Backend — `ids` param filtering

**Files:**
- Modify: `app/controllers/api/orders_controller.rb`
- Test: `spec/requests/api/orders_spec.rb`

- [ ] **Step 1: Add failing specs**

Open `spec/requests/api/orders_spec.rb` and append these four examples inside the existing `describe "GET /api/orders"` block (after the last existing example):

```ruby
context "when ids param is provided" do
  let(:order_a) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }
  let(:order_b) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }

  it "returns only the orders matching the given ids" do
    get "/api/orders", params: {ids: order_a.hashid}

    expect(response).to have_http_status(:ok)
    ids = response.parsed_body.map { |o| o["id"] }
    expect(ids).to eq([order_a.hashid])
  end

  it "excludes checking_out orders not in ids" do
    _other = order_b  # trigger creation

    get "/api/orders", params: {ids: order_a.hashid}

    ids = response.parsed_body.map { |o| o["id"] }
    expect(ids).to include(order_a.hashid)
    expect(ids).not_to include(order_b.hashid)
  end

  it "excludes an order in ids that is not checking_out" do
    completed = create(:commerce_order, :completed, :with_service_item, customer: customer)

    get "/api/orders", params: {ids: completed.hashid}

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq([])
  end

  it "handles multiple ids and returns all matched checking_out orders" do
    get "/api/orders", params: {ids: "#{order_a.hashid},#{order_b.hashid}"}

    ids = response.parsed_body.map { |o| o["id"] }
    expect(ids).to contain_exactly(order_a.hashid, order_b.hashid)
  end
end
```

- [ ] **Step 2: Run specs to confirm they fail**

```bash
source "$HOME/.rvm/scripts/rvm" && bundle exec rspec spec/requests/api/orders_spec.rb --format documentation
```

Expected: 4 new failures — controller does not yet filter by `ids`.

- [ ] **Step 3: Implement the controller change**

Replace the `index` action in `app/controllers/api/orders_controller.rb`:

```ruby
# frozen_string_literal: true

module Api
  class OrdersController < Api::BaseController
    def index
      orders = if params[:ids].present?
        hashids = params[:ids].split(",")
        begin
          scoped = Array(Commerce::Order.find_by_hashid(hashids))
          Commerce::Order.checking_out.where(id: scoped.map(&:id))
        rescue ActiveRecord::RecordNotFound
          Commerce::Order.none
        end
      else
        Commerce::Order.checking_out
      end
      render json: orders.map(&:to_string_hash_chat)
    end

    def destroy
      order = Commerce::Order.find_by_hashid(params[:id])
      order.update!(status: :cancelled, cancellation_reason: cancel_params[:cancellation_reason])
      head :no_content
    rescue ActiveRecord::RecordNotFound
      render_error(:order_not_found, :not_found)
    rescue ActiveRecord::RecordInvalid => e
      render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
    end

    private

    def cancel_params
      params.permit(:cancellation_reason)
    end
  end
end
```

- [ ] **Step 4: Run all orders specs**

```bash
source "$HOME/.rvm/scripts/rvm" && bundle exec rspec spec/requests/api/orders_spec.rb --format documentation
```

Expected: all examples pass (7 total — 3 existing + 4 new).

- [ ] **Step 5: Run rubocop on the controller**

```bash
source "$HOME/.rvm/scripts/rvm" && bundle exec rubocop app/controllers/api/orders_controller.rb
```

Expected: no offenses. Fix any reported offenses before continuing.

- [ ] **Step 6: Commit**

```bash
git add app/controllers/api/orders_controller.rb spec/requests/api/orders_spec.rb
git commit -m "✨ Filter GET /api/orders by optional ids param"
```

---

## Task 2: Extract `updateCollection` to `CareAppContext.jsx`

**Files:**
- Modify: `app/frontend/features/Chat/CareAppContext.jsx`
- Modify: `app/frontend/features/Chat/index.jsx`
- Test: `app/frontend/features/Chat/__tests__/CareAppContext.test.jsx`

- [ ] **Step 1: Write a failing test for `updateCollection`**

Open `app/frontend/features/Chat/__tests__/CareAppContext.test.jsx`.

At the top, add `updateCollection` to the import from `CareAppContext`:

```js
import {
  CareAppProvider,
  useCareApp,
  updateCollection,           // ← add this
  filterCustomersByBookings,
  filterOrdersByStatus,
  filterProvidersByAvailability,
} from "../CareAppContext"
```

Add this describe block before the existing `describe("filterCustomersByBookings", ...)`:

```js
describe("updateCollection", () => {
  it("updates an existing item matched by id", () => {
    const existing = new List([{ id: "1", name: "Alice" }, { id: "2", name: "Bob" }])
    const incoming = [{ id: "2", name: "Bob Updated" }]
    const result = updateCollection(incoming)(existing)
    expect(result.find(o => o.id === "2").name).toBe("Bob Updated")
  })

  it("appends items whose id is not in the existing list", () => {
    const existing = new List([{ id: "1", name: "Alice" }])
    const incoming = [{ id: "2", name: "Carol" }]
    const result = updateCollection(incoming)(existing)
    expect(result.size).toBe(2)
    expect(result.find(o => o.id === "2").name).toBe("Carol")
  })

  it("does not modify items absent from the incoming collection", () => {
    const existing = new List([{ id: "1", name: "Alice" }, { id: "2", name: "Bob" }])
    const incoming = [{ id: "2", name: "Bob Updated" }]
    const result = updateCollection(incoming)(existing)
    expect(result.find(o => o.id === "1").name).toBe("Alice")
  })
})
```

- [ ] **Step 2: Run the test to confirm it fails**

```bash
npx jest CareAppContext.test --no-coverage
```

Expected: 3 failures — `updateCollection` is not yet exported.

- [ ] **Step 3: Export `updateCollection` from `CareAppContext.jsx`**

Open `app/frontend/features/Chat/CareAppContext.jsx`. Add the export above the `CareAppProvider` function:

```js
import { createContext, useContext, useState } from "react"
import { List } from 'immutable'

const CareAppContext = createContext(null)

export function updateCollection(collection) {
  return (existing) => {
    const incomingById = Object.fromEntries(collection.map(c => [c.id, c]))
    const updated      = existing.map(c => incomingById[c.id] ?? c)
    const existingIds  = new Set(existing.map(c => c.id).toArray())
    const brandNew     = collection.filter(c => !existingIds.has(c.id))
    return updated.concat(brandNew)
  }
}

export function filterCustomersByBookings(customers, queue_status, map = (booking, customer) => ([ customer.name, booking["Queue ID"] ].join(' ')) ) {
  // ... unchanged
```

(Leave all existing functions untouched.)

- [ ] **Step 4: Update `Chat.jsx` to import `updateCollection`**

Open `app/frontend/features/Chat/index.jsx`.

Remove the local `updateCollection` function definition (lines 12–20):

```js
// DELETE these lines:
function updateCollection(collection) {
  return (existing) => {
    const incomingById = Object.fromEntries(collection.map(c => [c.id, c]))
    const updated = existing.map(c => incomingById[c.id] ?? c)
    const existingIds = new Set(existing.map(c => c.id).toArray())
    const brandNew = collection.filter(c => !existingIds.has(c.id))
    return updated.concat(brandNew)
  }
}
```

Add the import to the existing `CareAppContext` import line:

```js
import { useCareApp, updateCollection } from "./CareAppContext"
```

- [ ] **Step 5: Run tests to confirm everything still passes**

```bash
npx jest CareAppContext.test --no-coverage
npx jest "features/Chat/__tests__/index" --no-coverage
```

Expected: all pass.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/CareAppContext.jsx \
        app/frontend/features/Chat/index.jsx \
        app/frontend/features/Chat/__tests__/CareAppContext.test.jsx
git commit -m "♻️ Export updateCollection from CareAppContext"
```

---

## Task 3: Wire `OrderCheckoutPanel` to `GET /api/orders`

**Files:**
- Modify: `app/frontend/features/Chat/OrderCheckoutPanel/index.jsx`
- Test: `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/index.test.jsx`

- [ ] **Step 1: Rewrite the test helper and add new failing tests**

Replace the entire contents of `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/index.test.jsx` with:

```jsx
import { render, screen, fireEvent, act, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { List } from "immutable"
import { QueryClient, QueryClientProvider } from "@tanstack/react-query"
import { OrderCheckoutPanel } from "../index"
import { CareAppProvider, useCareApp } from "../../CareAppContext"

jest.mock("react-router-dom", () => ({
  useParams: jest.fn(),
  useNavigate: jest.fn(),
}))

const { useParams, useNavigate } = require("react-router-dom")

function makeQueryClient() {
  return new QueryClient({ defaultOptions: { queries: { retry: false } } })
}

function makeItem(overrides = {}) {
  return {
    id: overrides.id ?? 1,
    description: overrides.description ?? "Haircut",
    amount: { cents: 50000, currency_iso: "PHP" },
    unit_qty: 1,
    direction: "debit",
    percentage_display: null,
    ...overrides,
  }
}

const ITEM_A = makeItem({ id: 1, description: "Haircut" })
const ITEM_B = makeItem({ id: 2, description: "Hair color" })

const ORDER_SINGLE_ITEM = {
  id: "1",
  receipt_number: "ORD-2026-0001",
  customer: { name: "John Smith" },
  line_items: [ITEM_A],
  total: { cents: 50000, currency_iso: "PHP" },
}

const ORDER_MULTI_ITEM = {
  id: "2",
  receipt_number: "ORD-2026-0002",
  customer: { name: "Jane Doe" },
  line_items: [ITEM_A, ITEM_B],
  total: { cents: 170000, currency_iso: "PHP" },
}

function mockFetchSuccess(orders) {
  global.fetch = jest.fn().mockResolvedValue({
    ok: true,
    json: () => Promise.resolve(orders),
  })
}

function mockFetchError() {
  global.fetch = jest.fn().mockResolvedValue({
    ok: false,
    status: 500,
  })
}

function renderPanel({ orderIds = "1", fetchResponse = [ORDER_SINGLE_ITEM] } = {}) {
  const mockNavigate = jest.fn()
  useParams.mockReturnValue({ orderIds })
  useNavigate.mockReturnValue(mockNavigate)
  mockFetchSuccess(fetchResponse)

  const result = render(
    <QueryClientProvider client={makeQueryClient()}>
      <CareAppProvider>
        <OrderCheckoutPanel />
      </CareAppProvider>
    </QueryClientProvider>
  )
  return { ...result, mockNavigate }
}

describe("OrderCheckoutPanel", () => {
  beforeEach(() => {
    jest.clearAllMocks()
  })

  describe("loading state", () => {
    it("renders a loading message while the fetch is in flight", () => {
      renderPanel()
      expect(screen.getByText(/loading orders/i)).toBeInTheDocument()
    })

    it("renders the Checkout header during loading", () => {
      renderPanel()
      expect(screen.getByText(/checkout/i)).toBeInTheDocument()
    })

    it("renders a functional close button during loading", async () => {
      const { mockNavigate } = renderPanel()
      fireEvent.click(screen.getByRole("button", { name: /close checkout/i }))
      expect(mockNavigate).toHaveBeenCalledWith("/")
    })
  })

  describe("error state", () => {
    it("renders an error message when the fetch fails", async () => {
      const mockNavigate = jest.fn()
      useParams.mockReturnValue({ orderIds: "1" })
      useNavigate.mockReturnValue(mockNavigate)
      mockFetchError()

      render(
        <QueryClientProvider client={makeQueryClient()}>
          <CareAppProvider>
            <OrderCheckoutPanel />
          </CareAppProvider>
        </QueryClientProvider>
      )

      await screen.findByText(/failed to load orders/i)
    })
  })

  describe("rendering after successful fetch", () => {
    it("renders an OrderRow for each order in the fetch response", async () => {
      renderPanel({
        orderIds: "1,2",
        fetchResponse: [ORDER_SINGLE_ITEM, ORDER_MULTI_ITEM],
      })
      await screen.findByText("John Smith")
      expect(screen.getAllByText("John Smith").length).toBeGreaterThanOrEqual(1)
      expect(screen.getAllByText("Jane Doe").length).toBeGreaterThanOrEqual(1)
    })

    it("renders the Checkout header", async () => {
      renderPanel()
      await screen.findByText("John Smith")
      expect(screen.getByText(/checkout/i)).toBeInTheDocument()
    })

    it("navigates to / when close button is clicked", async () => {
      const { mockNavigate } = renderPanel()
      await screen.findByText("John Smith")
      const user = userEvent.setup()
      await user.click(screen.getByRole("button", { name: /close checkout/i }))
      expect(mockNavigate).toHaveBeenCalledWith("/")
    })

    it("sends the orderIds as the ids query param", async () => {
      renderPanel({ orderIds: "O1AB2,O3CD4", fetchResponse: [] })
      await waitFor(() => expect(global.fetch).toHaveBeenCalled())
      const url = global.fetch.mock.calls[0][0]
      expect(url).toContain("ids=O1AB2%2CO3CD4")
    })

    it("calls setOrders with the fetched orders merged into context", async () => {
      let capturedOrders = null
      const SpyConsumer = () => {
        const { orders } = useCareApp()
        capturedOrders = orders
        return null
      }
      render(
        <QueryClientProvider client={makeQueryClient()}>
          <CareAppProvider>
            <OrderCheckoutPanel />
            <SpyConsumer />
          </CareAppProvider>
        </QueryClientProvider>
      )
      mockFetchSuccess([ORDER_SINGLE_ITEM])
      useParams.mockReturnValue({ orderIds: "1" })
      useNavigate.mockReturnValue(jest.fn())

      await waitFor(() =>
        expect(capturedOrders?.find(o => o.id === "1")).toBeTruthy()
      )
    })
  })

  describe("removing a non-last item (no modal)", () => {
    it("does not show CancelOrderModal when a non-last item is removed", async () => {
      const user = userEvent.setup()
      renderPanel({ orderIds: "2", fetchResponse: [ORDER_MULTI_ITEM] })
      await screen.findByText("Haircut")
      await user.click(screen.getByText("Haircut"))
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }))
      expect(screen.queryByText(/cancel order\?/i)).not.toBeInTheDocument()
    })
  })

  describe("removing the last item (shows CancelOrderModal)", () => {
    it("shows CancelOrderModal when the only item's trash button is clicked", async () => {
      const user = userEvent.setup()
      renderPanel({ orderIds: "1", fetchResponse: [ORDER_SINGLE_ITEM] })
      await screen.findByText("Haircut")
      await user.click(screen.getByText("Haircut"))
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }))
      expect(screen.getByText(/cancel order\?/i)).toBeInTheDocument()
    })

    it("shows the correct receipt number in the modal", async () => {
      const user = userEvent.setup()
      renderPanel({ orderIds: "1", fetchResponse: [ORDER_SINGLE_ITEM] })
      await screen.findByText("Haircut")
      await user.click(screen.getByText("Haircut"))
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }))
      expect(screen.getByPlaceholderText("ORD-2026-0001")).toBeInTheDocument()
    })

    it("closes the modal without removing when Dismiss is clicked", async () => {
      const user = userEvent.setup()
      renderPanel({ orderIds: "1", fetchResponse: [ORDER_SINGLE_ITEM] })
      await screen.findByText("Haircut")
      await user.click(screen.getByText("Haircut"))
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }))
      expect(screen.getByText(/cancel order\?/i)).toBeInTheDocument()
      fireEvent.click(screen.getByRole("button", { name: /dismiss/i }))
      expect(screen.queryByText(/cancel order\?/i)).not.toBeInTheDocument()
      expect(screen.getByText("Haircut")).toBeInTheDocument()
    })

    it("closes the modal when Confirm is clicked with matching receipt number", async () => {
      jest.useFakeTimers()
      const user = userEvent.setup({ advanceTimers: jest.advanceTimersByTime })
      renderPanel({ orderIds: "1", fetchResponse: [ORDER_SINGLE_ITEM] })

      // Flush the async fetch before interacting
      await act(async () => { jest.advanceTimersByTime(0) })
      await screen.findByText("Haircut")

      await user.click(screen.getByText("Haircut"))
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }))
      expect(screen.getByText(/cancel order\?/i)).toBeInTheDocument()

      act(() => { jest.advanceTimersByTime(50) })

      const input = screen.getByPlaceholderText("ORD-2026-0001")
      fireEvent.change(input, { target: { value: "ORD-2026-0001" } })
      fireEvent.click(screen.getByRole("button", { name: /cancel order/i }))
      expect(screen.queryByText(/cancel order\?/i)).not.toBeInTheDocument()
      jest.useRealTimers()
    })
  })
})
```

- [ ] **Step 2: Run the tests to confirm they fail**

```bash
npx jest "OrderCheckoutPanel/__tests__/index" --no-coverage
```

Expected: multiple failures — component still reads from context, no fetch, no loading state.

- [ ] **Step 3: Implement the `OrderCheckoutPanel` changes**

Replace the full contents of `app/frontend/features/Chat/OrderCheckoutPanel/index.jsx`:

```jsx
import { useState, useEffect } from "react"
import { useParams, useNavigate } from "react-router-dom"
import { useMutation, useQuery } from "@tanstack/react-query"
import { useCareApp, updateCollection } from "../CareAppContext"
import { formatMoney } from "../moneyUtils"
import { OrderRow } from "./OrderRow"
import { CancelOrderModal } from "./CancelOrderModal"

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content
}

async function fetchOrders(ids) {
  const res = await fetch(`/api/orders?ids=${encodeURIComponent(ids)}`, {
    headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
    credentials: "same-origin",
  })
  if (!res.ok) throw new Error(`Failed to load orders: ${res.status}`)
  return res.json()
}

async function cancelOrder({ orderId, reason }) {
  const res = await fetch(`/api/orders/${orderId}`, {
    method: "DELETE",
    headers: {
      "Content-Type": "application/json",
      Accept: "application/json",
      "X-CSRF-Token": csrfToken(),
    },
    credentials: "same-origin",
    body: JSON.stringify({ cancellation_reason: reason }),
  })
  if (!res.ok) {
    const data = await res.json().catch(() => ({}))
    throw new Error(data.errors?.[0] ?? "Failed to cancel order")
  }
}

function LoadingShell({ onClose }) {
  return (
    <div className="flex flex-col h-full">
      <div className="flex flex-col flex-1 min-h-0 rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 overflow-hidden">
        <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">
            Checkout
          </span>
          <button
            type="button"
            onClick={onClose}
            className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
            aria-label="Close checkout"
          >
            ×
          </button>
        </div>
        <div className="flex-1 flex items-center justify-center">
          <p className="text-xs text-zinc-400 dark:text-zinc-500">Loading orders…</p>
        </div>
      </div>
    </div>
  )
}

export function OrderCheckoutPanel() {
  const { orderIds } = useParams()
  const navigate = useNavigate()
  const { setOrders } = useCareApp()
  const [cancelTarget, setCancelTarget] = useState(null)

  const { data: checkoutOrders = [], isLoading, isError } = useQuery({
    queryKey: ["orders", orderIds],
    queryFn: () => fetchOrders(orderIds),
    enabled: !!orderIds,
  })

  useEffect(() => {
    if (checkoutOrders.length > 0) setOrders(updateCollection(checkoutOrders))
  }, [checkoutOrders, setOrders])

  if (isLoading) return <LoadingShell onClose={() => navigate("/")} />

  if (isError) {
    return (
      <div className="flex flex-col h-full">
        <div className="flex flex-col flex-1 min-h-0 rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 overflow-hidden">
          <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
            <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">
              Checkout
            </span>
            <button
              type="button"
              onClick={() => navigate("/")}
              className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
              aria-label="Close checkout"
            >
              ×
            </button>
          </div>
          <div className="flex-1 flex items-center justify-center">
            <p className="text-xs text-zinc-400 dark:text-zinc-500">Failed to load orders.</p>
          </div>
        </div>
      </div>
    )
  }

  const grandTotalCents = checkoutOrders.reduce((sum, o) => sum + o.total.cents, 0)
  const currencyIso = checkoutOrders[0]?.total?.currency_iso ?? "PHP"

  const isMultiOrder = checkoutOrders.length > 1
  const autoRecipient = checkoutOrders[0]?.customer?.["name"] ?? null

  const { mutate: removeItem } = useMutation({
    mutationFn: ({ orderId, itemId }) =>
      fetch(`/api/orders/${orderId}/line_items/${itemId}`, {
        method: "DELETE",
        headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
        credentials: "same-origin",
      }).then(async res => {
        if (!res.ok) {
          const data = await res.json().catch(() => ({}))
          throw new Error(data.error ?? "Failed to remove item")
        }
      }),
    onSuccess: (_, { order, item }) => {
      setOrders(prev => prev.map(o => {
        if (o.id !== order.id) return o
        const newItems = (o.line_items ?? []).filter(li => li.id !== item.id)
        const newTotalCents = newItems.reduce((sum, li) => sum + (li.amount?.cents ?? 0), 0)
        return { ...o, line_items: newItems, total: { ...o.total, cents: newTotalCents } }
      }))
    },
  })

  const { mutate: doCancel } = useMutation({
    mutationFn: cancelOrder,
    onSuccess: (_, { orderId }) => {
      setOrders(prev => prev.filter(o => o.id !== orderId))
      setCancelTarget(null)
      const remaining = orderIds.split(",").filter(id => id !== orderId)
      remaining.length > 0 ? navigate(`/checkout/${remaining.join(",")}`) : navigate("/")
    },
  })

  function handlePay() {
    const params = new URLSearchParams({
      total: grandTotalCents,
      currency: currencyIso,
      multi: isMultiOrder ? "1" : "0",
      ...(autoRecipient ? { recipient: autoRecipient } : {}),
    })
    navigate(`/checkout/${orderIds}/payment?${params}`)
  }

  function handleRemoveItem(order, item) {
    const isLastItem = order.line_items?.length === 1
    if (isLastItem) {
      setCancelTarget({ order, item })
    } else {
      removeItem({ orderId: order.id, itemId: item.id, order, item })
    }
  }

  function handleCancelOrder({ reason }) {
    doCancel({ orderId: cancelTarget.order.id, reason })
  }

  return (
    <div className="flex flex-col h-full">
      <div className="flex flex-col flex-1 min-h-0 rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 overflow-hidden">

        {/* Header */}
        <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <div className="flex items-center gap-1.5">
            <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">
              Checkout
            </span>
            <span className="inline-flex items-center justify-center size-4 rounded-full bg-teal-500 text-white text-[10px] font-bold leading-none">
              {checkoutOrders.length}
            </span>
          </div>
          <button
            type="button"
            onClick={() => navigate('/')}
            className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
            aria-label="Close checkout"
          >
            ×
          </button>
        </div>

        {/* Order list */}
        <div className="flex-1 relative overflow-hidden">
          <div className="absolute inset-0 overflow-y-auto">
            {checkoutOrders.map(order => (
              <OrderRow
                key={order.id}
                order={order}
                onRemoveItem={handleRemoveItem}
              />
            ))}
          </div>
          {cancelTarget && (
            <CancelOrderModal
              order={cancelTarget.order}
              onConfirm={handleCancelOrder}
              onDismiss={() => setCancelTarget(null)}
            />
          )}
        </div>

        {/* Grand total */}
        <div className="px-4 py-3 border-t border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <p className="text-xs text-zinc-400 dark:text-zinc-500">Grand total</p>
          <p className="text-sm font-bold text-zinc-800 dark:text-zinc-100 tabular-nums">
            {formatMoney({ cents: grandTotalCents, currency_iso: currencyIso })}
          </p>
        </div>

      </div>

      {/* Pay button — outside the card */}
      <div className="flex justify-end pt-3">
        <button
          type="button"
          onClick={handlePay}
          className="px-5 py-1.5 rounded-xl text-sm font-semibold bg-teal-500 text-white hover:bg-teal-600 transition"
        >
          Pay
        </button>
      </div>
    </div>
  )
}
```

- [ ] **Step 4: Run the tests**

```bash
npx jest "OrderCheckoutPanel/__tests__/index" --no-coverage
```

Expected: all pass.

- [ ] **Step 5: Run the full checkout panel test suite**

```bash
npx jest "OrderCheckoutPanel" --no-coverage
```

Expected: all pass (index, OrderRow, LineItem, CancelOrderModal, PaymentStep).

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/OrderCheckoutPanel/index.jsx \
        app/frontend/features/Chat/OrderCheckoutPanel/__tests__/index.test.jsx
git commit -m "✨ Wire OrderCheckoutPanel to GET /api/orders with loading state"
```
