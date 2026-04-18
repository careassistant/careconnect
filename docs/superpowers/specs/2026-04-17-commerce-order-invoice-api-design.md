# Commerce Order & Invoice API Design

**Date:** 2026-04-17
**Branch:** chat-checkout-ui-process

---

## Overview

Five REST endpoints to support the checkout UI payment flow:

1. List orders currently in checkout
2. Cancel an order
3. Remove a line item from an order
4. Create an invoice from one or more orders (with payment)
5. Show an invoice

---

## Section 1 — Routes & Controllers

```
GET    /api/orders                                → Api::OrdersController#index
DELETE /api/orders/:id                            → Api::OrdersController#destroy
DELETE /api/orders/:id/line_items/:line_item_id  → Api::Orders::LineItemsController#destroy
POST   /api/invoices                              → Api::InvoicesController#create
GET    /api/invoices/:id                          → Api::InvoicesController#show
```

All routes are tenant-scoped via `Api::BaseController` (`authenticate_account!` + `switch_tenant!`).

All resource identifiers in URLs and request bodies are **hashids**, not integer database IDs. Both `Commerce::Order` and `Commerce::Invoice` include `Commerce::HashID`. Order hashids use prefix `O`, invoice hashids use prefix `I`, and order item hashids use prefix `<order_hashid>:`.

---

## Section 2 — Service Layer

### GET /api/orders

Returns all orders currently in the `checking_out` status. The checkout UI calls this on mount to populate the order list.

```ruby
orders = Commerce::Order.checking_out
render json: orders.map(&:to_string_hash_chat)
```

**Response shape (array):**
```json
[
  {
    "id": "O1AB2",
    "receipt_number": "ORD-0042",
    "status": "checking_out",
    "total": { "cents": 7500, "currency_iso": "PHP" },
    "customer": { "name": "Maria Santos" },
    "line_items": [
      { "id": "LI-XYZ", "description": "Consultation", "amount": { "cents": 7500, "currency_iso": "PHP" } }
    ]
  }
]
```

Returns an empty array when no orders are in `checking_out`.

---

### DELETE /api/orders/:id

Cancels an order. Called when the user removes the last line item from an order (the frontend first shows a confirm modal and collects a reason).

```ruby
order = Commerce::Order.find_by_hashid(params[:id])
order.update!(status: :cancelled, cancellation_reason: params[:cancellation_reason])
head :no_content
```

**Request body:**
```json
{ "cancellation_reason": "Cancelled at checkout" }
```

`cancellation_reason` defaults to `"Cancelled at checkout"` on the frontend when the user leaves the field blank. The `Commerce::Order` model validates presence of `cancellation_reason` when status is `cancelled`, so it must be passed in the same `update!` call as the status transition — `transition_to!` is not used here because it does not accept extra attributes.

Returns `204 No Content` on success.

---

### DELETE /api/orders/:id/line_items/:line_item_id

```ruby
order     = Commerce::Order.find_by_hashid(params[:order_id])
line_item = order.line_items.find_by_hashid(params[:id])

# Guard: last item must cancel the order instead
return render_error(:last_item, 422) if order.line_items.count == 1

line_item.destroy!
order.save!   # recalculates totals (no after_destroy callback by design)
```

### POST /api/invoices

**Request body:**
```json
{
  "order_ids": ["O1AB2", "O3CD4"],
  "recipient_name": "Maria Santos",
  "payment": { "method": "cash", "tendered_cents": 15000 }
}
```

- `order_ids` are **hashids** (prefix `O`), resolved via `Commerce::Order.find_by_hashid`
- `recipient_name` is required when `order_ids.length > 1`; for single orders the recipient is derived from the order's `.customer`
- `change_cents` is computed server-side: `tendered_cents - invoice.total_cents`
- Only `"cash"` is currently handled by `payments.cash!`; other methods are accepted but skip payment creation

**Flow (wrapped in a single transaction):**
```ruby
# Array() normalises: find_by_hashid returns one record for a single hashid, Array for multiple
orders    = Array(Commerce::Order.find_by_hashid(params[:order_ids]))
recipient = orders.size > 1 ? Customer::Record.find_or_create_by!(name: params[:recipient_name]) : nil
invoice   = Commerce::Order.where(id: orders.map(&:id))
              .issue_invoice(recipient:)
              .dispatch_inbound
orders.each { |o| o.update!(status: :completed) }

# Tendered guard runs here (after dispatch) because order.total_cents is 0 at controller entry —
# recalculate_totals runs before autosave computes child amounts. invoice.total_cents is authoritative.
raise TenderedInsufficientError if cash? && tendered_cents < invoice.total_cents

invoice.payments.cash!(amount: invoice.total, tendered: Money.new(tendered_cents))
```

The entire flow is wrapped in one transaction. `TenderedInsufficientError` (a `StandardError` subclass) propagates out of the transaction block — Rails rolls back and the action rescues it to render 422.

### GET /api/invoices/:id

```ruby
invoice = Commerce::Invoice.find_by_hashid(params[:id])
render json: invoice.to_string_hash_chat
```

Response is shaped by `to_string :chat` on `Commerce::Invoice` (keys: `id`, `receipt_number`, `status`, `total`, `recipient`). Integer columns like `total_cents` and `direction` are not included.

---

## Section 2a — InvoiceIssuance Changes

### `issue_invoice` class method — add optional `recipient:` param

```ruby
def issue_invoice(collection = nil, recipient: nil)
  Dispatch.new(
    orders:          collection.presence || all,
    recipient:       @issue_invoice_to,
    commission_to:   @approve_commission_to,
    line_items_via:  @invoice_line_items_via,
    force_recipient: recipient
  )
end
```

### `Dispatch` — add `force_recipient` option

```ruby
option :force_recipient, optional: true

def to(direction)
  raise ArgumentError, "recipient required for multi-order invoices" if orders.count > 1 && force_recipient.nil?

  groups = force_recipient ? { force_recipient => orders.to_a } : orders.group_by(&recipient)
  invoices = groups.map { |rcpt, grp| create_invoice(rcpt, grp) }
  invoices.one? ? invoices.first : invoices
end
```

**Behavior by case:**

| Orders | `recipient` param | Recipient source |
|---|---|---|
| Single | omitted | Order's `.customer` (existing behavior) |
| Multiple | `Customer::Record` | `force_recipient` — all orders billed to this customer |

`finalize_invoice` already stamps `invoice_id` on orders via `update_columns` before the orders are transitioned to `completed`, which makes the `Order#on_completed` callback a no-op (its guard checks `invoice_id.nil?`).

---

## Section 3 — Error Handling

### Shared error response shape

```json
{ "error": "orders_not_ready", "details": { "order_ids": [15], "statuses": { "15": "confirmed" } } }
```

Add `rescue_from` handlers to `Api::BaseController`.

### GET /api/orders

No error cases — always returns 200 with an array (possibly empty).

### DELETE /api/orders/:id

| Condition | Status | Error key |
|---|---|---|
| Order not found (bad hashid) | 404 | `order_not_found` |
| Order is already terminal (completed/cancelled) | 422 | AR validation errors via `errors.full_messages` |

The 422 body uses the shape `{ "errors": ["..."] }` (array of strings) rather than the single-key `{ "error": "..." }` shape.

### DELETE /api/orders/:id/line_items/:line_item_id

| Condition | Status | Error key |
|---|---|---|
| Order not found | 404 | `order_not_found` |
| Line item not found / belongs to different order | 404 | `line_item_not_found` |
| Order is terminal | 422 | `order_not_modifiable` (enforced by `OrderItem#order_is_modifiable`) |
| Last item on the order | 422 | `last_item` — item is NOT destroyed; frontend shows cancel-order modal |

### POST /api/invoices

| Condition | Status | Error key |
|---|---|---|
| `order_ids` missing/empty | 422 | `order_ids_blank` |
| `recipient_name` missing when multi-order | 422 | `recipient_name_required` |
| Any order hashid not found or undecodable | 404 | `orders_not_found` |
| Any order not `checking_out` | 422 | `orders_not_ready` + offending ids and statuses |
| Cash tendered < invoice total | 422 | `tendered_insufficient` (checked inside transaction after dispatch) |
| Payment AR validation fails | 422 | surfaces via `payment.errors` |

### GET /api/invoices/:id

| Condition | Status | Error key |
|---|---|---|
| Invoice not found | 404 | `invoice_not_found` |

---

## Section 4 — Testing

### Request specs

**`GET /api/orders`**
- returns only `checking_out` orders (excludes `pending`, `completed`, etc.)
- returns empty array when no orders are `checking_out`
- includes expected keys: `id`, `receipt_number`, `status`, `total`

**`DELETE /api/orders/:id`**
- cancels with provided reason, returns 204; order status is `cancelled` and reason is persisted
- cancels with default reason `"Cancelled at checkout"` when provided
- 404 `order_not_found` when hashid is invalid
- 422 with `errors` array when order is already in a terminal status

**`DELETE /api/orders/:id/line_items/:line_item_id`**
- destroys item and recalculates order totals
- 404 when order not found
- 404 when line item belongs to a different order
- 422 `order_not_modifiable` when order is completed
- 422 `last_item` when it is the only item — item is not destroyed

**`POST /api/invoices`**
- single order: creates invoice with order's customer as recipient, transitions order to `completed`, records payment, returns invoice JSON
- multi-order same customer: one combined invoice covering all orders
- multi-order with `recipient_name`: find-or-creates `Customer::Record`, one combined invoice, all orders completed
- 422 `recipient_name_required` when multi-order and name omitted
- 404 when any order id does not exist
- 422 `orders_not_ready` when any order is not `checking_out`
- 422 `tendered_insufficient` when cash tendered < invoice total (rolls back entirely — no orphaned invoice, orders remain `checking_out`)
- 422 when payment AR validation fails
- no payment created when method is not `"cash"`

**`GET /api/invoices/:id`**
- returns `to_string_hash_chat` shape: `id` (hashid), `receipt_number`, `status`, `total` (Money hash), `recipient`
- 404 when invoice not found

### Unit specs

**`InvoiceIssuance::Dispatch`**
- `force_recipient` groups all orders under the given customer regardless of their own `.customer`
- raises `ArgumentError` when `orders.count > 1` and `force_recipient` is nil

---

## Section 5 — Frontend Wiring

All API calls use the `X-CSRF-Token` header sourced from `document.querySelector('meta[name="csrf-token"]')?.content` and `credentials: "same-origin"`.

Server state is managed with **`@tanstack/react-query`** v5. Local order state lives in `CareAppContext` as an Immutable.js List and is updated optimistically via `setOrders`.

### Component → Endpoint Map

| Component | File | Endpoint | Library |
|---|---|---|---|
| `OrderCheckoutPanel` | `app/frontend/features/Chat/OrderCheckoutPanel/index.jsx` | `DELETE /api/orders/:id/line_items/:line_item_id` | `useMutation` |
| `OrderCheckoutPanel` | `app/frontend/features/Chat/OrderCheckoutPanel/index.jsx` | `DELETE /api/orders/:id` | `useMutation` |
| `OrderPaymentPanel` | `app/frontend/features/Chat/OrderPaymentPanel/index.jsx` | `POST /api/invoices` | `useMutation` |
| `InvoicePage` | `app/frontend/pages/InvoicePage.jsx` | `GET /api/invoices/:id` | `useQuery` |

### OrderCheckoutPanel

Loaded at `/checkout/:orderIds`. Displays all `checking_out` orders by filtering the local `CareAppContext` state — it does **not** call `GET /api/orders` directly (orders are bootstrapped from the context on app load).

**Remove line item (`removeItem` mutation):**
- Calls `DELETE /api/orders/:orderId/line_items/:itemId`
- On success: updates local `orders` list — removes the item and recomputes `total.cents` from remaining items
- Guard: if the item being removed is the last item, skips the API call and opens `CancelOrderModal` instead

**Cancel order (`doCancel` mutation):**
- Triggered from `CancelOrderModal` after user types the receipt number and optionally edits the reason (defaults to `"Cancelled at checkout"`)
- Calls `DELETE /api/orders/:orderId` with `{ cancellation_reason }`
- On success: removes the order from local state; navigates to `/checkout/<remaining-ids>` or `/` when no orders remain

### OrderPaymentPanel

Loaded at `/checkout/:orderIds/payment`. Collects payment method and tendered amount via `PaymentStep`.

**Create invoice (`mutate`):**
- Calls `POST /api/invoices` with `{ order_ids, payment: { method, tendered_cents }, recipient_name? }`
- On success: navigates to `/invoice/:invoiceId`
- `PaymentStep` receives `isSubmitting` and `error` props; button shows "Processing…" while pending and renders the error message above the button when the mutation fails

### InvoicePage

Loaded at `/invoice/:id`.

**Fetch invoice (`useQuery`):**
- Calls `GET /api/invoices/:id`
- Renders receipt with `order_items`, amounts, and aggregated cash payment summary (total tendered / change)
- The close button and action buttons carry `print:hidden` so they are hidden when the user prints the receipt
