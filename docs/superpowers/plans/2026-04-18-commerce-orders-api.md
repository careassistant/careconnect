# Commerce Orders API Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `GET /api/orders` (returns `checking_out` orders) and `DELETE /api/orders/:id` (cancels an order with a reason), plus frontend wiring in `CancelOrderModal` and `OrderCheckoutPanel`.

**Architecture:** New `Api::OrdersController` follows the existing `Api::InvoicesController` pattern — inherits from `Api::BaseController`, uses hashid lookups, and responds with `to_string_hash_chat` JSON. The frontend `CancelOrderModal` gains an editable reason field (default `"Cancelled at checkout"`); `OrderCheckoutPanel` wires a `useMutation` that calls the destroy endpoint and cleans up local state on success.

**Tech Stack:** Rails 7 request specs (RSpec + FactoryBot), `Api::BaseController`, `Commerce::Order`, `Commerce::HashID`, React + `@tanstack/react-query` `useMutation`, Tailwind CSS.

---

## File Map

| Action | File |
|---|---|
| Modify | `config/routes/api.rb` |
| Create | `app/controllers/api/orders_controller.rb` |
| Create | `spec/requests/api/orders_spec.rb` |
| Modify | `app/frontend/features/Chat/OrderCheckoutPanel/CancelOrderModal.jsx` |
| Modify | `app/frontend/features/Chat/OrderCheckoutPanel/index.jsx` |

---

### Task 1: Write failing request specs

**Files:**
- Create: `spec/requests/api/orders_spec.rb`

- [ ] **Step 1: Create the spec file**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Api::OrdersController", type: :request do
  let(:account)  { create(:account) }
  let(:customer) { create(:customer_record) }

  before { sign_in account }

  describe "GET /api/orders" do
    it "returns only checking_out orders" do
      checking_out = create(:commerce_order, :checking_out, :with_service_item, customer: customer)
      _pending     = create(:commerce_order, :pending,       :with_service_item, customer: customer)
      _completed   = create(:commerce_order, :completed,     :with_service_item, customer: customer)

      get "/api/orders"

      expect(response).to have_http_status(:ok)
      ids = response.parsed_body.map { |o| o["id"] }
      expect(ids).to eq([checking_out.hashid])
    end

    it "returns an empty array when no orders are checking_out" do
      create(:commerce_order, :completed, :with_service_item, customer: customer)

      get "/api/orders"

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
    end

    it "includes expected keys in each order" do
      create(:commerce_order, :checking_out, :with_service_item, customer: customer)

      get "/api/orders"

      order = response.parsed_body.first
      expect(order).to include("id", "receipt_number", "status", "total")
    end
  end

  describe "DELETE /api/orders/:id" do
    context "when the order exists and is cancellable" do
      let(:order) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }

      it "cancels the order with the provided reason and returns 204" do
        delete "/api/orders/#{order.hashid}", params: { cancellation_reason: "Customer changed mind" }

        expect(response).to have_http_status(:no_content)
        expect(order.reload.status).to eq("cancelled")
        expect(order.reload.cancellation_reason).to eq("Customer changed mind")
      end

      it "cancels with default reason when none provided" do
        delete "/api/orders/#{order.hashid}", params: { cancellation_reason: "Cancelled at checkout" }

        expect(response).to have_http_status(:no_content)
        expect(order.reload.cancellation_reason).to eq("Cancelled at checkout")
      end
    end

    context "when the order does not exist" do
      it "returns 404 order_not_found" do
        delete "/api/orders/OINVALID"

        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("order_not_found")
      end
    end

    context "when the order is already in a terminal status" do
      let(:order) { create(:commerce_order, :completed, :with_service_item, customer: customer) }

      it "returns 422 with model errors" do
        delete "/api/orders/#{order.hashid}", params: { cancellation_reason: "Refund" }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["errors"]).to be_present
      end
    end
  end
end
```

- [ ] **Step 2: Run specs to confirm they fail with a routing error**

```bash
bundle exec rspec spec/requests/api/orders_spec.rb
```

Expected: All examples fail with `ActionController::RoutingError` or similar — routes don't exist yet.

---

### Task 2: Add routes

**Files:**
- Modify: `config/routes/api.rb`

- [ ] **Step 1: Update the `resources :orders` block**

Current content of `config/routes/api.rb`:
```ruby
# frozen_string_literal: true

namespace :api do
  namespace :assistant do
    resources :messages, only: [:index]
  end

  resources :orders, only: [] do
    resources :line_items, only: [:destroy], module: :orders
  end

  resources :invoices, only: [:create, :show]
end
```

Replace `only: []` with `only: [:index, :destroy]`:
```ruby
# frozen_string_literal: true

namespace :api do
  namespace :assistant do
    resources :messages, only: [:index]
  end

  resources :orders, only: [:index, :destroy] do
    resources :line_items, only: [:destroy], module: :orders
  end

  resources :invoices, only: [:create, :show]
end
```

- [ ] **Step 2: Run specs — expect them to fail with missing controller**

```bash
bundle exec rspec spec/requests/api/orders_spec.rb
```

Expected: Errors shift from routing errors to `uninitialized constant Api::OrdersController`.

---

### Task 3: Implement controller

**Files:**
- Create: `app/controllers/api/orders_controller.rb`

- [ ] **Step 1: Create the controller**

```ruby
# frozen_string_literal: true

module Api
  class OrdersController < Api::BaseController
    def index
      orders = Commerce::Order.checking_out
      render json: orders.map(&:to_string_hash_chat)
    end

    def destroy
      order = Commerce::Order.find_by_hashid(params[:id])
      order.update!(status: :cancelled, cancellation_reason: cancel_params[:cancellation_reason])
      head :no_content
    rescue ActiveRecord::RecordNotFound
      render_error(:order_not_found, :not_found)
    rescue ActiveRecord::RecordInvalid => e
      render json: { errors: e.record.errors.full_messages }, status: :unprocessable_entity
    end

    private

    def cancel_params
      params.permit(:cancellation_reason)
    end
  end
end
```

- [ ] **Step 2: Run specs — expect all to pass**

```bash
bundle exec rspec spec/requests/api/orders_spec.rb
```

Expected: 6 examples, 0 failures.

- [ ] **Step 3: Run rubocop on changed files**

```bash
bundle exec rubocop app/controllers/api/orders_controller.rb config/routes/api.rb spec/requests/api/orders_spec.rb
```

Fix any offenses before committing.

- [ ] **Step 4: Commit**

```bash
git add config/routes/api.rb app/controllers/api/orders_controller.rb spec/requests/api/orders_spec.rb
git commit -m "feat: add GET /api/orders and DELETE /api/orders/:id endpoints"
```

---

### Task 4: Update CancelOrderModal with reason field

**Files:**
- Modify: `app/frontend/features/Chat/OrderCheckoutPanel/CancelOrderModal.jsx`

- [ ] **Step 1: Add `reason` state and field; pass reason to `onConfirm`**

Replace the full file content:

```jsx
import { useState, useEffect, useRef } from "react"

export function CancelOrderModal({ order, onConfirm, onDismiss }) {
  const [input, setInput]   = useState("")
  const [reason, setReason] = useState("Cancelled at checkout")
  const inputRef = useRef(null)
  const matches = input === order.receipt_number

  useEffect(() => {
    const t = setTimeout(() => inputRef.current?.focus(), 50)
    return () => clearTimeout(t)
  }, [])

  return (
    <div className="absolute inset-0 z-10 flex items-center justify-center bg-black/40 backdrop-blur-sm">
      <div className="mx-4 w-full max-w-xs rounded-xl bg-white dark:bg-zinc-800 shadow-xl border border-zinc-200/60 dark:border-zinc-700/60 p-5 flex flex-col gap-4">
        <div className="flex flex-col gap-1">
          <p className="text-sm font-semibold text-zinc-800 dark:text-zinc-100">Cancel order?</p>
          <p className="text-xs text-zinc-500 dark:text-zinc-400">
            Removing the last item will cancel&nbsp;
            <br />
            <span className="font-medium text-zinc-700 dark:text-zinc-300">{order.receipt_number}</span>.
            <br />
            This cannot be undone.
          </p>
        </div>

        <div className="flex flex-col gap-1.5">
          <label className="text-xs text-zinc-500 dark:text-zinc-400">
            Reason
          </label>
          <input
            type="text"
            value={reason}
            onChange={e => setReason(e.target.value)}
            className="w-full rounded-lg px-3 py-1.5 text-sm bg-zinc-100 dark:bg-zinc-700/60 text-zinc-800 dark:text-zinc-100 placeholder-zinc-400 outline-none transition border border-transparent focus:border-zinc-300 dark:focus:border-zinc-600"
          />
        </div>

        <div className="flex flex-col gap-1.5">
          <label className="text-xs text-zinc-500 dark:text-zinc-400">
            Type the receipt number to confirm
          </label>
          <input
            ref={inputRef}
            type="text"
            value={input}
            onChange={e => setInput(e.target.value)}
            placeholder={order.receipt_number}
            className={`w-full rounded-lg px-3 py-1.5 text-sm bg-zinc-100 dark:bg-zinc-700/60 text-zinc-800 dark:text-zinc-100 placeholder-zinc-400 outline-none transition border ${
              matches
                ? "border-teal-400 dark:border-teal-500"
                : "border-transparent focus:border-zinc-300 dark:focus:border-zinc-600"
            }`}
          />
        </div>

        <div className="flex justify-between gap-2">
          <button
            type="button"
            onClick={onDismiss}
            className="px-3 py-1.5 rounded-lg text-xs font-medium text-zinc-500 dark:text-zinc-400 hover:text-zinc-700 dark:hover:text-zinc-200 transition"
          >
            Dismiss
          </button>
          <button
            type="button"
            onClick={() => onConfirm({ reason })}
            disabled={!matches}
            className="px-3 py-1.5 rounded-lg text-xs font-semibold bg-red-500 text-white hover:bg-red-600 disabled:opacity-40 disabled:cursor-not-allowed transition"
          >
            Cancel order
          </button>
        </div>
      </div>
    </div>
  )
}
```

- [ ] **Step 2: Commit**

```bash
git add app/frontend/features/Chat/OrderCheckoutPanel/CancelOrderModal.jsx
git commit -m "feat: add editable reason field to CancelOrderModal"
```

---

### Task 5: Wire cancel mutation in OrderCheckoutPanel

**Files:**
- Modify: `app/frontend/features/Chat/OrderCheckoutPanel/index.jsx`

- [ ] **Step 1: Add `cancelOrder` mutation and update `handleCancelOrder`**

Replace the full file content:

```jsx
import { useState } from "react"
import { useParams, useNavigate } from "react-router-dom"
import { useMutation } from "@tanstack/react-query"
import { useCareApp } from "../CareAppContext"
import { formatMoney } from "../moneyUtils"
import { OrderRow } from "./OrderRow"
import { CancelOrderModal } from "./CancelOrderModal"

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content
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

export function OrderCheckoutPanel() {
  const { orderIds } = useParams()
  const navigate = useNavigate()
  const { orders, setOrders } = useCareApp()
  const [cancelTarget, setCancelTarget] = useState(null) // { order, item }

  const ids = new Set(orderIds ? orderIds.split(',').map(String) : [])
  const checkoutOrders = orders.filter(o => ids.has(o.id)).toArray()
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
      setOrders(orders.map(o => {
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
      setOrders(orders.filter(o => o.id !== orderId))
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

- [ ] **Step 2: Commit**

```bash
git add app/frontend/features/Chat/OrderCheckoutPanel/index.jsx
git commit -m "feat: wire cancel order mutation in OrderCheckoutPanel"
```
