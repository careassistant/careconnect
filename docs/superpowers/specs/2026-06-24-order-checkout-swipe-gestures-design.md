# Order Checkout — Swipe Gestures & Touch-Friendly Line Items

**Date:** 2026-06-24
**Branch:** order-checkout-gestures
**Status:** Approved design

## Goal

Make the Order Checkout panel touch-friendly with swipe gestures on individual
line items, mirroring the established `BookingRow` swipe pattern (`@use-gesture/react`).
Add attendant information to the order header, and introduce a new backend
endpoint to update a line item's quantity.

## Scope

- **Swipe LEFT** on any line item → reveals trash → calls `onRemove`.
- **Swipe RIGHT** on core fixed items (service/product) → reveals a `[−] qty [+]`
  stepper that holds open (iOS-style); after the qty changes, a deeper swipe-right
  commits the change via a new PATCH endpoint.
- **Attendant info** (name + id) added to the `OrderRow` header.
- **Touch resizing** of line item rows and tap targets.
- Replaces the existing tap-select → trash interaction on `LineItem` entirely.

Out of scope: order-level swipe gestures, gesture support on `BookingRow`
(unchanged), any shared swipe abstraction.

## Approach

Mirror the `BookingRow` pattern **inline in `LineItem.jsx`** using `useDrag`.
No shared abstraction is introduced — `BookingRow`'s left/right semantics differ
enough (start/finish/transfer/cancel) that extraction would be leaky, and there
is only one new consumer (YAGNI). If a third swipe consumer appears later,
extract then.

Gesture library: `@use-gesture/react` `useDrag` (already a dependency, used by
`BookingRow`).

## Key facts (verified)

- `hashid` serializes to the `id` key (see `ToStringAttributes#to_string_hash`,
  `name = 'id' if attribute == :hashid`). So `order.id`, `item.id`, and
  `order.attendant.id` are all hashids, used directly in API paths.
- `Order#to_string :chat` already serializes `attendant`
  (`{ id, name, availability, in_progress_queue }`, **optional/nullable**) and
  `line_items`.
- `OrderItem#to_string :chat` serializes `id` (hashid), `kind`, `description`,
  `unit_qty`, `unit_price`, `direction`, `amount_type`, `amount`, etc.
- `OrderItem#compute_amount` recomputes `amount = unit_price * unit_qty` on save;
  `recalculate_order_totals` re-saves the order, recomputing percentage
  adjustments against the new subtotal. A server round-trip keeps all displayed
  amounts correct.
- Core kinds: `service`, `product` (`OrderItem::CORE_KINDS`). Only core **fixed**
  items get qty controls.
- `OrderItem` validates `unit_qty` numericality `greater_than: 0`.
- Existing route: `resources :line_items, only: [:destroy], module: :orders`.

## Backend — quantity-update endpoint

### Route (`config/routes/api.rb`)

```ruby
resources :orders, only: [:index, :destroy] do
  resources :line_items, only: [:update, :destroy], module: :orders
end
```

### Controller (`API::Orders::LineItemsController#update`)

- Reuse existing `set_order` / `set_line_item` before_actions (404 handling).
- Guard `order.modifiable?` → `render_error(:order_not_modifiable, :unprocessable_entity)`
  (mirrors `destroy`).
- Permit `unit_qty` (integer). Reject `unit_qty.to_i < 1` →
  `render_error(:invalid_quantity, :unprocessable_entity)`.
- `@line_item.update!(unit_qty:)` — triggers `compute_amount` and
  `recalculate_order_totals`.
- **Respond with the updated order JSON:** `render json: @order.reload.to_string_hash_chat`.
  Returning the full order (not 204) lets the client pick up the recomputed
  line-item amount, percentage adjustments, and order total in one shot — the
  client cannot accurately recompute percentage adjustments on its own.

### Request spec additions (`spec/requests/api/orders/line_items_spec.rb`)

- `PATCH` success: qty change updates `unit_qty`, line item `amount`, and order
  `total`; response body is the updated order hash.
- `unit_qty: 0` (and negative) → 422 `invalid_quantity`, no change.
- Order not modifiable (completed) → 422 `order_not_modifiable`.
- Line item belonging to a different order → 404 `line_item_not_found`.

## Frontend — `LineItem` gesture model

State machine per line-item row, driven by `useDrag` (axis `x`, `filterTaps`,
threshold + velocity like `BookingRow`). Constants follow the `BookingRow`
naming style.

```
OPEN_THRESHOLD_PX    ~80    // swipe-right distance to hold the stepper open
COMMIT_THRESHOLD_PX  ~200   // deeper swipe-right distance to commit a qty change
DELETE_THRESHOLD_PX  ~150   // swipe-left distance to remove (matches BookingRow feel)
SWIPE_VELOCITY       0.3
```

### Behaviour

**Swipe LEFT (all line items):**
- Reveals trash affordance on the right edge.
- Past `DELETE_THRESHOLD` or fast flick → animate out → `onRemove()`.
- `onRemove` keeps existing `OrderRow → handleRemoveItem` routing
  (last-item-in-order routes to the cancel-order modal).

**Swipe RIGHT (core fixed items only):**
- Past `OPEN_THRESHOLD`, the row **holds open** (iOS-style, not a continuous
  hold) revealing a `[−] qty [+]` stepper in the left gutter. `dragX` settles to
  the stepper width.
- Stepper is interactive while held:
  - `+` increments, `−` decrements; `−` is **disabled at qty 1** (to remove,
    swipe left instead).
  - Qty edits are local UI state until committed.
- If qty **unchanged**: release / tap-outside snaps the row closed.
- If qty **changed**: `COMMIT_THRESHOLD` arms. Dragging the held-open row farther
  right past it → animate out → `onUpdateQty(order, item, newQty)` → PATCH → close.
  The far-swipe **is** the commit (no modal/confirm button). Releasing before
  `COMMIT_THRESHOLD` snaps back to the open position.

**Non-core / adjustment items** (tax, discount, tip, %, etc.):
- Swipe-right disabled (no stepper). Swipe-left-delete only.

**Removed:** the old tap-select → reveal-trash-button interaction on `LineItem`
is deleted (and its `useClickOutside`-based `selected` state), replaced by the
swipe model. `useClickOutside` may still be used to close an open stepper on
outside tap.

### Prop wiring

- `LineItem` gains `onUpdateQty(newQty)` (in addition to existing `onRemove`),
  and needs `item.kind` / `item.amount_type` to decide if the stepper applies
  (already present in the serialized item).
- `OrderRow` gains an `onUpdateQty` prop, passed to each core `LineItem` as
  `onUpdateQty={(newQty) => onUpdateQty(order, item, newQty)}`.
- `index.jsx` adds an `updateQty` mutation:
  - `PATCH /api/orders/:orderId/line_items/:itemId` with `{ unit_qty }`.
  - `onSuccess` replaces the order in context with the returned updated-order
    JSON (`setOrders(prev => prev.map(o => o.id === updated.id ? updated : o))`),
    keeping totals/adjustments in sync.

## Frontend — `OrderRow` attendant header

Current header shows `customer.name` + `receipt_number`. Add attendant:
- Render `attendant.name` with the `attendant.id` (hashid code) as a subtle
  secondary element (e.g. small muted text).
- When `attendant` is null, render nothing (or "Unassigned") — `attendant` is
  optional.

## Touch sizing

- Line-item row min-height ~52–56px (from 44px).
- Stepper `+`/`−` buttons ~`size-9` (36px) tap targets.
- Increased horizontal padding / gap for comfortable thumb reach.
- Stay within the existing zinc / teal token palette.

## Testing

**`LineItem.test.jsx`** (rewrite — `BookingRow.test.jsx` shows gesture simulation):
- Swipe-left past threshold calls `onRemove`.
- Swipe-right past open threshold reveals the stepper (core fixed item).
- `+` / `−` adjust displayed qty; `−` disabled at qty 1.
- After a qty change, far swipe-right calls `onUpdateQty` with the new qty.
- Adjustment / non-core items render no stepper; swipe-right is a no-op.

**`OrderRow.test.jsx`:**
- Renders attendant name + id when present; renders nothing/"Unassigned" when null.
- `onUpdateQty` is plumbed to core line items.

**`line_items_spec.rb`:** the `update` cases listed above.

## Verification criteria

1. `bundle exec rspec spec/requests/api/orders/line_items_spec.rb` green.
2. Jest suites for `LineItem`, `OrderRow`, `index` green.
3. Manual: on a touch device / emulation — swipe-left removes an item;
   swipe-right opens the stepper, +/− adjusts, deeper swipe commits and the
   order total updates; attendant shows in the header.
