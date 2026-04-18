# Commerce Orders API Design

**Date:** 2026-04-18
**Branch:** chat-checkout-ui-process

---

## Overview

Two REST endpoints to support the checkout UI order management flow:

1. List orders currently in checkout
2. Cancel an order (with reason)

---

## Section 1 — Routes

```
GET    /api/orders      → Api::OrdersController#index
DELETE /api/orders/:id  → Api::OrdersController#destroy
```

Change in `config/routes/api.rb` — add `index` and `destroy` to the existing `resources :orders` block:

```ruby
resources :orders, only: [:index, :destroy] do
  resources :line_items, only: [:destroy], module: :orders
end
```

All routes are tenant-scoped via `Api::BaseController` (`authenticate_account!` + `switch_tenant!`).

Resource identifiers in URLs are **hashids**. `Commerce::Order` includes `Commerce::HashID` with prefix `O`.

---

## Section 2 — Controller

New file: `app/controllers/api/orders_controller.rb`

```ruby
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

**Design decisions:**

- `index` uses `to_string_hash_chat` — the same shape the checkout panel already reads from `CareAppContext` (`id` as hashid, `total` as Money hash, `line_items`, `customer`, etc.)
- `destroy` uses `update!` directly rather than `transition_to!` because `cancellation_reason` must be set in the same call — `Commerce::Order` validates its presence when status is `cancelled`
- `RecordInvalid` rescue catches both invalid transitions (e.g. cancelling a completed order) and blank `cancellation_reason`, surfacing model errors

---

## Section 3 — Frontend

### `CancelOrderModal`

Add a reason field pre-filled with `"Cancelled at checkout"` that the user can edit. The `onConfirm` callback receives `{ reason }`.

### `OrderCheckoutPanel`

Wire `useMutation` calling `DELETE /api/orders/:id` with `cancellation_reason`.

On success:
- Remove the cancelled order from the Immutable List via `setOrders`
- Clear `cancelTarget`
- If multiple orders remain in the URL, redirect to `/checkout/<remaining_ids>`
- If it was the only order, navigate to `/`

```js
const { mutate: cancelOrder } = useMutation({
  mutationFn: ({ orderId, reason }) =>
    fetch(`/api/orders/${orderId}`, {
      method: "DELETE",
      headers: {
        "Content-Type": "application/json",
        Accept: "application/json",
        "X-CSRF-Token": csrfToken(),
      },
      credentials: "same-origin",
      body: JSON.stringify({ cancellation_reason: reason }),
    }).then(res => { if (!res.ok) throw new Error("Failed to cancel order") }),
  onSuccess: (_, { orderId }) => {
    setOrders(orders.filter(o => o.id !== orderId))
    setCancelTarget(null)
    const remaining = orderIds.split(",").filter(id => id !== orderId)
    remaining.length > 0 ? navigate(`/checkout/${remaining.join(",")}`) : navigate("/")
  },
})
```

---

## Section 4 — Error Handling

### GET /api/orders

No error cases — always returns an array (empty if no `checking_out` orders exist).

### DELETE /api/orders/:id

| Condition | Status | Error key / body |
|---|---|---|
| Order hashid not found | 404 | `order_not_found` |
| Invalid transition (e.g. already completed) | 422 | `{ errors: [...] }` from model |
| `cancellation_reason` blank | 422 | `{ errors: [...] }` from model |

---

## Section 5 — Testing

### Request specs

**`GET /api/orders`**
- returns only `checking_out` orders as a JSON array
- excludes orders in other statuses (e.g. `pending`, `completed`)
- returns empty array when no orders are in `checking_out`

**`DELETE /api/orders/:id`**
- cancels the order with the provided reason, returns 204
- cancels with default reason `"Cancelled at checkout"` when none provided
- 404 when order hashid not found
- 422 with model errors when order is already in a terminal status
