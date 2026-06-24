# Order Checkout Swipe Gestures Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add touch-friendly swipe gestures to Order Checkout line items — swipe-left to remove, swipe-right to reveal a `[−] qty [+]` stepper that commits a quantity change via a deeper swipe — plus attendant info in the order header and a new backend quantity-update endpoint.

**Architecture:** Mirror the existing `BookingRow` swipe pattern (`@use-gesture/react` `useDrag`) inline in `LineItem.jsx`. A new `PATCH /api/orders/:order_id/line_items/:id` endpoint updates `unit_qty` and returns the recomputed order JSON; the frontend replaces the order in `CareAppContext`. No shared swipe abstraction is introduced (YAGNI — one new consumer).

**Tech Stack:** Rails (request specs), React 19, `@use-gesture/react`, `@tanstack/react-query`, Jest + React Testing Library, Tailwind v4.

## Global Constraints

- Ruby: use `with-rvm` prefix for all Ruby commands (RVM is a shell function). e.g. `with-rvm bundle exec rspec ...`.
- `hashid` serializes to the JSON key `id` (`ToStringAttributes#to_string_hash`). `order.id`, `item.id`, `order.attendant.id` are all hashids and go directly into API paths.
- `attendant` is **optional/nullable** on `Commerce::Order`. Serialized shape: `{ id, name, availability, in_progress_queue }`.
- Core line-item kinds (qty-editable): `service`, `product` (`OrderItem::CORE_KINDS`). All others are adjustments (no stepper).
- `OrderItem` validates `unit_qty` numericality `greater_than: 0`.
- Error responses use `render_error(:key, :status)` → `{ error: "key" }` with the given HTTP status.
- Opaque swipe foreground uses `backgroundColor: "var(--cc-panel-bg)"` (same as `BookingRow`).
- Do NOT auto-commit unless explicitly told. This plan's commit steps stage + commit per task; if running under the project's no-auto-commit rule, stage only and let the user commit. Follow GITMOJI.md for messages.

---

## File Structure

- `config/routes/api.rb` — add `:update` to the nested `line_items` resource.
- `app/controllers/api/orders/line_items_controller.rb` — add `#update`.
- `spec/requests/api/orders/line_items_spec.rb` — add PATCH request specs.
- `app/frontend/features/Chat/OrderCheckoutPanel/LineItem.jsx` — rewrite: swipe gestures + qty stepper, replacing tap-select.
- `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/LineItem.test.jsx` — rewrite for the swipe model.
- `app/frontend/features/Chat/OrderCheckoutPanel/OrderRow.jsx` — attendant header + pass `onUpdateQty` to core items only.
- `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/OrderRow.test.jsx` — attendant render + swipe-based interaction.
- `app/frontend/features/Chat/OrderCheckoutPanel/index.jsx` — `updateQty` mutation + plumbing.
- `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/index.test.jsx` — update removeItem tests to swipe; add updateQty test.

---

## Task 1: Backend — line-item quantity update endpoint

**Files:**
- Modify: `config/routes/api.rb:15-17`
- Modify: `app/controllers/api/orders/line_items_controller.rb`
- Test: `spec/requests/api/orders/line_items_spec.rb`

**Interfaces:**
- Produces: `PATCH /api/orders/:order_id/line_items/:id` with body `{ unit_qty: <int> }`. On success returns `200` with the updated order's `to_string_hash_chat` JSON. Errors: `422 { error: "order_not_modifiable" }`, `422 { error: "invalid_quantity" }`, `404 { error: "order_not_found" | "line_item_not_found" }`.

- [ ] **Step 1: Write the failing request specs**

Append to `spec/requests/api/orders/line_items_spec.rb` (inside the top-level `RSpec.describe` block, after the existing `DELETE` describe):

```ruby
  describe "PATCH /api/orders/:order_id/line_items/:id" do
    let(:order) { create(:commerce_order, :checking_out) }

    context "with a valid quantity" do
      let!(:item) { create(:commerce_order_item, :service, order: order, unit_price_cents: 50_000, unit_qty: 1) }

      it "updates unit_qty and recomputes the item amount" do
        patch "/api/orders/#{order.hashid}/line_items/#{item.hashid}",
          params: {unit_qty: 3}

        expect(response).to have_http_status(:ok)
        expect(item.reload.unit_qty).to eq(3)
        expect(item.amount_cents).to eq(150_000)
      end

      it "returns the updated order hash with the recomputed total" do
        patch "/api/orders/#{order.hashid}/line_items/#{item.hashid}",
          params: {unit_qty: 2}

        body = response.parsed_body
        expect(body["id"]).to eq(order.hashid)
        expect(body["total"]["cents"]).to eq(100_000)
      end
    end

    context "with a non-positive quantity" do
      let!(:item) { create(:commerce_order_item, :service, order: order, unit_qty: 1) }

      it "returns 422 invalid_quantity and does not change the item" do
        expect {
          patch "/api/orders/#{order.hashid}/line_items/#{item.hashid}", params: {unit_qty: 0}
        }.not_to change { item.reload.unit_qty }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("invalid_quantity")
      end
    end

    context "when the order is not modifiable" do
      let!(:order_with_item) do
        o = create(:commerce_order, :with_service_item)
        o.update_columns(status: "completed", completed_at: Time.current)
        o
      end

      it "returns 422 order_not_modifiable" do
        item = order_with_item.line_items.first
        patch "/api/orders/#{order_with_item.hashid}/line_items/#{item.hashid}", params: {unit_qty: 2}
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("order_not_modifiable")
      end
    end

    context "when the line item belongs to a different order" do
      let(:other_order) { create(:commerce_order, :checking_out) }
      let!(:other_item) { create(:commerce_order_item, :service, order: other_order) }

      it "returns 404 line_item_not_found" do
        patch "/api/orders/#{order.hashid}/line_items/#{other_item.hashid}", params: {unit_qty: 2}
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("line_item_not_found")
      end
    end
  end
```

- [ ] **Step 2: Run the specs to verify they fail**

Run: `with-rvm bundle exec rspec spec/requests/api/orders/line_items_spec.rb -e "PATCH"`
Expected: FAIL — `update` route/action does not exist (routing error / 404 No route matches `[PATCH]`).

- [ ] **Step 3: Add the route**

In `config/routes/api.rb`, change the nested resource (line 16):

```ruby
  resources :orders, only: [:index, :destroy] do
    resources :line_items, only: [:update, :destroy], module: :orders
  end
```

- [ ] **Step 4: Add the controller action**

In `app/controllers/api/orders/line_items_controller.rb`, add `#update` above the `private` section (after `destroy`):

```ruby
      def update
        return render_error(:order_not_modifiable, :unprocessable_entity) unless @order.modifiable?
        return render_error(:invalid_quantity, :unprocessable_entity) if line_item_params[:unit_qty].to_i < 1

        @line_item.update!(unit_qty: line_item_params[:unit_qty])
        render json: @order.reload.to_string_hash_chat
      end
```

And add the params reader to the `private` section:

```ruby
      def line_item_params
        params.permit(:unit_qty)
      end
```

- [ ] **Step 5: Run the specs to verify they pass**

Run: `with-rvm bundle exec rspec spec/requests/api/orders/line_items_spec.rb`
Expected: PASS (all DELETE and PATCH examples green).

- [ ] **Step 6: Rubocop the changed Ruby files**

Run: `with-rvm bundle exec rubocop config/routes/api.rb app/controllers/api/orders/line_items_controller.rb spec/requests/api/orders/line_items_spec.rb`
Expected: no offenses (autocorrect with `-A` and re-run if any appear).

- [ ] **Step 7: Commit**

```bash
git add config/routes/api.rb app/controllers/api/orders/line_items_controller.rb spec/requests/api/orders/line_items_spec.rb
git commit -m "✨ Add line item quantity update endpoint"
```

---

## Task 2: Frontend — `LineItem` swipe gestures + qty stepper

**Files:**
- Modify (rewrite): `app/frontend/features/Chat/OrderCheckoutPanel/LineItem.jsx`
- Test (rewrite): `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/LineItem.test.jsx`

**Interfaces:**
- Consumes: nothing from other tasks.
- Produces: `LineItem` props `{ item, isAdjustment = false, onRemove, onUpdateQty }`.
  - `onRemove()` — called on swipe-left past threshold (all items).
  - `onUpdateQty(newQty)` — called on commit-swipe after a qty change. When **absent**, the qty stepper is disabled (adjustment / non-core items pass no `onUpdateQty`).
  - The decrement button is disabled at qty 1; `aria-label`s: `Decrease quantity`, `Increase quantity`. Remove affordance keeps `aria-label={`Remove ${item.description}`}`.

- [ ] **Step 1: Write the failing tests**

Replace the entire contents of `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/LineItem.test.jsx` with:

```jsx
import { render, screen, fireEvent, act } from "@testing-library/react";
import { LineItem } from "../LineItem";

const ITEM_DEBIT = {
  id: 1,
  description: "Haircut",
  amount: { cents: 50000, currency_iso: "PHP" },
  unit_qty: 1,
  direction: "debit",
  percentage_display: null,
};

const ITEM_CREDIT = {
  id: 2,
  description: "Discount",
  amount: { cents: 10000, currency_iso: "PHP" },
  unit_qty: 1,
  direction: "credit",
  percentage_display: null,
};

function swipeLeft(target) {
  act(() => fireEvent.pointerDown(target, { clientX: 300, pointerId: 1, button: 0, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerMove(target, { clientX: 40, pointerId: 1, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerUp(target, { clientX: 40, pointerId: 1, button: 0, buttons: 0, isPrimary: true }));
}

function swipeRight(target, toX = 320) {
  act(() => fireEvent.pointerDown(target, { clientX: 30, pointerId: 1, button: 0, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerMove(target, { clientX: toX, pointerId: 1, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerUp(target, { clientX: toX, pointerId: 1, button: 0, buttons: 0, isPrimary: true }));
}

function renderItem(props = {}) {
  const defaults = {
    item: ITEM_DEBIT,
    onRemove: jest.fn(),
    onUpdateQty: jest.fn(),
  };
  const merged = { ...defaults, ...props };
  return { ...render(<LineItem {...merged} />), props: merged };
}

describe("LineItem", () => {
  beforeEach(() => {
    jest.useFakeTimers();
  });
  afterEach(() => jest.useRealTimers());

  describe("rendering", () => {
    it("renders the item description", () => {
      renderItem();
      expect(screen.getByText("Haircut")).toBeInTheDocument();
    });

    it("renders the formatted price", () => {
      renderItem();
      expect(screen.getByText(/500\.00/)).toBeInTheDocument();
    });

    it("renders the qty multiplier when unit_qty is greater than 1", () => {
      renderItem({ item: { ...ITEM_DEBIT, unit_qty: 3 } });
      expect(screen.getByText(/×\s*3/)).toBeInTheDocument();
    });

    it("prefixes the price with a minus sign for credit items", () => {
      renderItem({ item: ITEM_CREDIT, onUpdateQty: undefined });
      expect(screen.getByText(/−/)).toBeInTheDocument();
    });
  });

  describe("swipe left → remove", () => {
    it("calls onRemove after swiping left past the threshold", () => {
      const { props } = renderItem();
      swipeLeft(screen.getByText("Haircut"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onRemove).toHaveBeenCalledTimes(1);
    });
  });

  describe("swipe right → qty stepper (core items)", () => {
    it("reveals the stepper after swiping right past the open threshold", () => {
      renderItem();
      swipeRight(screen.getByText("Haircut"), 140);
      act(() => jest.advanceTimersByTime(200));
      expect(screen.getByRole("button", { name: /increase quantity/i })).toBeInTheDocument();
      expect(screen.getByRole("button", { name: /decrease quantity/i })).toBeInTheDocument();
    });

    it("disables the decrement button at qty 1", () => {
      renderItem();
      swipeRight(screen.getByText("Haircut"), 140);
      act(() => jest.advanceTimersByTime(200));
      expect(screen.getByRole("button", { name: /decrease quantity/i })).toBeDisabled();
    });

    it("commits the new qty via onUpdateQty after increment + deeper swipe", () => {
      const { props } = renderItem();
      // Open the stepper
      swipeRight(screen.getByText("Haircut"), 140);
      act(() => jest.advanceTimersByTime(200));
      // Increment to 2
      fireEvent.click(screen.getByRole("button", { name: /increase quantity/i }));
      // Deeper swipe to commit
      swipeRight(screen.getByText("Haircut"), 360);
      act(() => jest.advanceTimersByTime(240));
      expect(props.onUpdateQty).toHaveBeenCalledWith(2);
    });

    it("does not commit when qty is unchanged", () => {
      const { props } = renderItem();
      swipeRight(screen.getByText("Haircut"), 140);
      act(() => jest.advanceTimersByTime(200));
      swipeRight(screen.getByText("Haircut"), 360);
      act(() => jest.advanceTimersByTime(240));
      expect(props.onUpdateQty).not.toHaveBeenCalled();
    });
  });

  describe("adjustment / non-core items", () => {
    it("renders no stepper when onUpdateQty is not provided", () => {
      renderItem({ item: ITEM_CREDIT, isAdjustment: true, onUpdateQty: undefined });
      swipeRight(screen.getByText("Discount"), 200);
      act(() => jest.advanceTimersByTime(200));
      expect(screen.queryByRole("button", { name: /increase quantity/i })).not.toBeInTheDocument();
    });

    it("still allows swipe-left remove for adjustment items", () => {
      const { props } = renderItem({ item: ITEM_CREDIT, isAdjustment: true, onUpdateQty: undefined });
      swipeLeft(screen.getByText("Discount"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onRemove).toHaveBeenCalledTimes(1);
    });
  });
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `yarn test app/frontend/features/Chat/OrderCheckoutPanel/__tests__/LineItem.test.jsx`
Expected: FAIL — the swipe behaviour and stepper do not exist yet (old `LineItem` uses tap-select; `increase quantity` button not found).

- [ ] **Step 3: Rewrite `LineItem.jsx`**

Replace the entire contents of `app/frontend/features/Chat/OrderCheckoutPanel/LineItem.jsx` with:

```jsx
import { useState, useRef } from "react";
import { useDrag } from "@use-gesture/react";
import clsx from "clsx";
import { formatMoney } from "../moneyUtils";
import { useClickOutside } from "@/hooks/useClickOutside";

const OPEN_THRESHOLD_PX = 80;
const COMMIT_THRESHOLD_PX = 200;
const DELETE_THRESHOLD_PX = 150;
const SWIPE_VELOCITY = 0.3;
const STEPPER_OPEN_PX = 112;
const SETTLE_MS = 220;

function Amount({ item }) {
  const isCredit = item.direction === "credit";

  return (
    <span
      className={clsx(
        "ml-auto text-xs flex-shrink-0 font-medium tabular-nums",
        isCredit ? "text-green-600 dark:text-green-400" : "text-zinc-600 dark:text-zinc-300",
      )}
    >
      {isCredit ? "−" : ""}
      {formatMoney(item.amount)}
    </span>
  );
}

function StepperButton({ label, disabled, onClick, children }) {
  return (
    <button
      type="button"
      aria-label={label}
      disabled={disabled}
      onClick={(e) => {
        e.stopPropagation();
        onClick();
      }}
      className={clsx(
        "inline-flex size-9 items-center justify-center rounded-full text-lg font-bold leading-none",
        "bg-white/80 text-zinc-700 shadow-sm dark:bg-zinc-900/70 dark:text-zinc-100",
        disabled && "opacity-40",
      )}
    >
      {children}
    </button>
  );
}

export function LineItem({ item, isAdjustment = false, onRemove, onUpdateQty }) {
  const canEditQty = !!onUpdateQty;
  const isCredit = item.direction === "credit";

  const rowRef = useRef(null);
  const [dragX, setDragX] = useState(0);
  const [settling, setSettling] = useState(false);
  const [open, setOpen] = useState(false);
  const [qty, setQty] = useState(item.unit_qty);

  const changed = qty !== item.unit_qty;

  const close = () => {
    setOpen(false);
    setQty(item.unit_qty);
    setDragX(0);
  };

  useClickOutside(rowRef, close, { enabled: open });

  const bind = useDrag(
    ({ active, movement: [mx], velocity: [vx], cancel }) => {
      // Swipe left → remove (all items).
      if (mx < 0) {
        if (open) {
          cancel();
          return;
        }
        if (active) {
          setDragX(mx);
          return;
        }
        const shouldRemove = mx <= -DELETE_THRESHOLD_PX || vx > SWIPE_VELOCITY;
        setSettling(true);
        if (shouldRemove) {
          setDragX(-window.innerWidth);
          setTimeout(() => {
            onRemove?.();
            setDragX(0);
            setSettling(false);
          }, SETTLE_MS);
        } else {
          setDragX(0);
          setTimeout(() => setSettling(false), 180);
        }
        return;
      }

      // Swipe right → qty stepper (core items only).
      if (!canEditQty) {
        cancel();
        return;
      }
      if (active) {
        setDragX(mx);
        return;
      }

      const pastCommit = mx >= COMMIT_THRESHOLD_PX || vx > SWIPE_VELOCITY;
      if (open && changed && pastCommit) {
        setSettling(true);
        setDragX(window.innerWidth);
        const committedQty = qty;
        setTimeout(() => {
          onUpdateQty?.(committedQty);
          close();
          setSettling(false);
        }, SETTLE_MS);
        return;
      }

      setSettling(true);
      if (mx >= OPEN_THRESHOLD_PX || open) {
        setOpen(true);
        setDragX(STEPPER_OPEN_PX);
      } else {
        setDragX(0);
      }
      setTimeout(() => setSettling(false), 180);
    },
    {
      axis: "x",
      filterTaps: true,
      enabled: !settling,
      from: () => [dragX, 0],
    },
  );

  const swipeLeft = dragX < 0;
  const showStepper = canEditQty && (dragX > 0 || open);
  const atDeleteThreshold = dragX <= -DELETE_THRESHOLD_PX;
  const atCommitThreshold = changed && dragX >= COMMIT_THRESHOLD_PX;

  return (
    <div ref={rowRef} className="relative overflow-hidden">
      {swipeLeft && (
        <div
          className={clsx(
            "absolute inset-0 flex items-center justify-end px-5",
            atDeleteThreshold ? "bg-red-500" : "bg-red-400",
          )}
        >
          <svg viewBox="0 0 16 16" fill="currentColor" className="size-4 text-white">
            <path d="M6.5 1h3a.5.5 0 0 1 0 1h-3a.5.5 0 0 1 0-1Z" />
            <path
              fillRule="evenodd"
              d="M2 4.5a.5.5 0 0 1 .5-.5h11a.5.5 0 0 1 0 1H13v8a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V5H2.5a.5.5 0 0 1-.5-.5ZM5 5v8h6V5H5Z"
            />
          </svg>
        </div>
      )}

      {showStepper && (
        <div
          className={clsx(
            "absolute inset-0 flex items-center gap-3 px-4",
            atCommitThreshold ? "bg-teal-500" : "bg-teal-50 dark:bg-teal-900/20",
          )}
        >
          <StepperButton
            label="Decrease quantity"
            disabled={qty <= 1}
            onClick={() => setQty((q) => Math.max(1, q - 1))}
          >
            −
          </StepperButton>
          <span className="min-w-5 text-center text-sm font-semibold tabular-nums text-zinc-800 dark:text-zinc-100">
            {qty}
          </span>
          <StepperButton label="Increase quantity" onClick={() => setQty((q) => q + 1)}>
            +
          </StepperButton>
          {atCommitThreshold && (
            <span className="ml-auto text-xs font-bold text-white">Save × {qty}</span>
          )}
        </div>
      )}

      <div
        {...bind()}
        role="button"
        tabIndex={0}
        className="relative flex min-h-[52px] cursor-grab items-center gap-2 px-1 -mx-1 select-none"
        style={{
          transform: `translateX(${dragX}px)`,
          transition: settling ? `transform ${SETTLE_MS}ms ease` : "none",
          backgroundColor: "var(--cc-panel-bg)",
          touchAction: "pan-y",
          willChange: "transform",
        }}
      >
        <span
          className={clsx(
            "text-xs truncate",
            isCredit ? "text-green-600 dark:text-green-400" : "text-zinc-500 dark:text-zinc-400",
          )}
        >
          <span className={clsx(isAdjustment && "pl-10")}>{item.description}</span>
          {item.unit_qty > 1 && <span className="ml-1 text-zinc-400">× {item.unit_qty}</span>}
          {item.percentage_display && (
            <span className="ml-1 text-zinc-400">({item.percentage_display})</span>
          )}
        </span>
        <Amount item={item} />
      </div>
    </div>
  );
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `yarn test app/frontend/features/Chat/OrderCheckoutPanel/__tests__/LineItem.test.jsx`
Expected: PASS (all rendering, swipe-left-remove, stepper, commit, and adjustment cases green).

- [ ] **Step 5: Lint the changed file**

Run: `npx eslint app/frontend/features/Chat/OrderCheckoutPanel/LineItem.jsx`
Expected: no errors.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/OrderCheckoutPanel/LineItem.jsx app/frontend/features/Chat/OrderCheckoutPanel/__tests__/LineItem.test.jsx
git commit -m "✨ Swipe gestures and qty stepper on checkout line items"
```

---

## Task 3: Frontend — `OrderRow` attendant header + qty plumbing

**Files:**
- Modify: `app/frontend/features/Chat/OrderCheckoutPanel/OrderRow.jsx`
- Test: `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/OrderRow.test.jsx`

**Interfaces:**
- Consumes: `LineItem` (`onRemove`, `onUpdateQty` props from Task 2).
- Produces: `OrderRow` props `{ order, onRemoveItem, onUpdateQty }`.
  - `onUpdateQty(order, item, newQty)` — passed only to **core** line items (those in `groupLineItems(...).core`), wired as `onUpdateQty={(newQty) => onUpdateQty(order, item, newQty)}`.
  - Adjustment items receive no `onUpdateQty` (stepper disabled).
  - Header renders `order.attendant.name` and `order.attendant.id` when `attendant` is present; renders nothing attendant-related when null.

- [ ] **Step 1: Write the failing tests**

Replace the entire contents of `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/OrderRow.test.jsx` with:

```jsx
import { render, screen, fireEvent, act } from "@testing-library/react";
import { OrderRow } from "../OrderRow";

const ITEM_A = {
  id: 101,
  kind: "service",
  description: "Haircut",
  amount: { cents: 50000, currency_iso: "PHP" },
  unit_qty: 1,
  direction: "debit",
  percentage_display: null,
};

const ITEM_B = {
  id: 102,
  kind: "product",
  description: "Hair color",
  amount: { cents: 120000, currency_iso: "PHP" },
  unit_qty: 1,
  direction: "debit",
  percentage_display: null,
};

const ADJUSTMENT = {
  id: 103,
  kind: "discount",
  description: "Loyalty discount",
  amount: { cents: 10000, currency_iso: "PHP" },
  unit_qty: 1,
  direction: "credit",
  percentage_display: null,
};

const ORDER = {
  id: 1,
  receipt_number: "ORD-2026-0001",
  customer: { name: "John Smith" },
  attendant: { id: "P-ABC", name: "Alice Cruz" },
  line_items: [ITEM_A, ITEM_B, ADJUSTMENT],
  total: { cents: 160000, currency_iso: "PHP" },
};

function swipeLeft(target) {
  act(() => fireEvent.pointerDown(target, { clientX: 300, pointerId: 1, button: 0, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerMove(target, { clientX: 40, pointerId: 1, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerUp(target, { clientX: 40, pointerId: 1, button: 0, buttons: 0, isPrimary: true }));
}

function renderRow(props = {}) {
  const defaults = {
    order: ORDER,
    onRemoveItem: jest.fn(),
    onUpdateQty: jest.fn(),
  };
  const merged = { ...defaults, ...props };
  return { ...render(<OrderRow {...merged} />), props: merged };
}

describe("OrderRow", () => {
  beforeEach(() => {
    jest.useFakeTimers();
    jest.clearAllMocks();
  });
  afterEach(() => jest.useRealTimers());

  describe("rendering", () => {
    it("renders the customer name", () => {
      renderRow();
      expect(screen.getByText("John Smith")).toBeInTheDocument();
    });

    it("renders the receipt number", () => {
      renderRow();
      expect(screen.getByText("ORD-2026-0001")).toBeInTheDocument();
    });

    it("renders the attendant name and id when present", () => {
      renderRow();
      expect(screen.getByText("Alice Cruz")).toBeInTheDocument();
      expect(screen.getByText(/P-ABC/)).toBeInTheDocument();
    });

    it("renders no attendant name when attendant is null", () => {
      renderRow({ order: { ...ORDER, attendant: null } });
      expect(screen.queryByText("Alice Cruz")).not.toBeInTheDocument();
    });

    it("renders one row per line_item", () => {
      renderRow();
      expect(screen.getByText("Haircut")).toBeInTheDocument();
      expect(screen.getByText("Hair color")).toBeInTheDocument();
      expect(screen.getByText("Loyalty discount")).toBeInTheDocument();
    });
  });

  describe("interactions", () => {
    it("calls onRemoveItem with (order, item) when a line item is swiped left", () => {
      const { props } = renderRow();
      swipeLeft(screen.getByText("Haircut"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onRemoveItem).toHaveBeenCalledWith(ORDER, ITEM_A);
    });
  });
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `yarn test app/frontend/features/Chat/OrderCheckoutPanel/__tests__/OrderRow.test.jsx`
Expected: FAIL — attendant is not rendered, and `onUpdateQty` is not plumbed.

- [ ] **Step 3: Update `OrderRow.jsx`**

Replace the entire contents of `app/frontend/features/Chat/OrderCheckoutPanel/OrderRow.jsx` with:

```jsx
import { LineItem } from "./LineItem";

const CORE_KINDS = ["service", "product"];

function groupLineItems(items) {
  const core = [];
  const adjustments = [];
  for (const item of items) {
    if (CORE_KINDS.includes(item.kind)) core.push(item);
    else adjustments.push(item);
  }
  adjustments.sort((a, b) =>
    a.direction === b.direction ? 0 : a.direction === "debit" ? -1 : 1,
  );
  return { core, adjustments };
}

export function OrderRow({ order, onRemoveItem, onUpdateQty }) {
  const { core, adjustments } = groupLineItems(order.line_items ?? []);
  const hasItems = core.length > 0 || adjustments.length > 0;
  const attendant = order.attendant;

  return (
    <div className="px-4 py-3 border-b border-zinc-100 dark:border-zinc-700/60 last:border-0">
      <div className="flex items-center justify-between gap-2 mb-1.5">
        <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
          {order.customer?.["name"] ?? "—"}
        </span>
        <span className="text-xs text-zinc-400 dark:text-zinc-500 flex-shrink-0">
          {order.receipt_number}
        </span>
      </div>
      {attendant && (
        <div className="flex items-center gap-1.5 mb-1.5 text-xs text-zinc-500 dark:text-zinc-400">
          <span className="truncate">{attendant.name}</span>
          <span className="text-zinc-400 dark:text-zinc-500">· {attendant.id}</span>
        </div>
      )}
      {hasItems ? (
        <>
          {core.map((item) => (
            <LineItem
              key={item.id}
              item={item}
              onRemove={() => onRemoveItem(order, item)}
              onUpdateQty={(newQty) => onUpdateQty(order, item, newQty)}
            />
          ))}
          {adjustments.length > 0 && (
            <div className="mt-1 pt-1 border-t border-dashed border-zinc-200 dark:border-zinc-700/40">
              {adjustments.map((item) => (
                <LineItem
                  key={item.id}
                  item={item}
                  isAdjustment={true}
                  onRemove={() => onRemoveItem(order, item)}
                />
              ))}
            </div>
          )}
        </>
      ) : (
        <span className="text-xs text-zinc-400 italic">No line items</span>
      )}
    </div>
  );
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `yarn test app/frontend/features/Chat/OrderCheckoutPanel/__tests__/OrderRow.test.jsx`
Expected: PASS.

- [ ] **Step 5: Lint the changed file**

Run: `npx eslint app/frontend/features/Chat/OrderCheckoutPanel/OrderRow.jsx`
Expected: no errors.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/OrderCheckoutPanel/OrderRow.jsx app/frontend/features/Chat/OrderCheckoutPanel/__tests__/OrderRow.test.jsx
git commit -m "✨ Show attendant in order header and plumb qty updates"
```

---

## Task 4: Frontend — `index.jsx` updateQty mutation + migrate remove tests

**Files:**
- Modify: `app/frontend/features/Chat/OrderCheckoutPanel/index.jsx`
- Test: `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/index.test.jsx`

**Interfaces:**
- Consumes: `OrderRow` (`onUpdateQty(order, item, newQty)` from Task 3).
- Produces: a `updateQty` mutation that `PATCH`es `/api/orders/:orderId/line_items/:itemId` with `{ unit_qty }`, and on success replaces the returned order in context: `setOrders(prev => prev.map(o => o.id === updated.id ? updated : o))`. `OrderRow` receives `onUpdateQty={handleUpdateQty}`.

- [ ] **Step 1: Migrate the existing remove tests to swipe + add the updateQty test**

In `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/index.test.jsx`:

(a) Add fake timers and a swipe helper near the top (after the imports / helpers, before `describe`):

```jsx
function swipeLeftEl(target) {
  act(() => fireEvent.pointerDown(target, { clientX: 300, pointerId: 1, button: 0, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerMove(target, { clientX: 40, pointerId: 1, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerUp(target, { clientX: 40, pointerId: 1, button: 0, buttons: 0, isPrimary: true }));
}

function swipeRightEl(target, toX) {
  act(() => fireEvent.pointerDown(target, { clientX: 30, pointerId: 1, button: 0, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerMove(target, { clientX: toX, pointerId: 1, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerUp(target, { clientX: toX, pointerId: 1, button: 0, buttons: 0, isPrimary: true }));
}
```

(b) The existing `makeItem` lacks `kind`. Add `kind: overrides.kind ?? "service"` to its returned object so items are core (qty-editable):

```jsx
function makeItem(overrides = {}) {
  return {
    id: overrides.id ?? 1,
    kind: overrides.kind ?? "service",
    description: overrides.description ?? "Haircut",
    amount: { cents: 50000, currency_iso: "PHP" },
    unit_qty: 1,
    direction: "debit",
    percentage_display: null,
    ...overrides,
  };
}
```

(c) Replace the **"removeItem mutation — panel reflects context update"**, **"removing a non-last item (no modal)"**, and **"removing the last item (shows CancelOrderModal)"** describe blocks: every place that did `await user.click(screen.getByText("X"))` followed by clicking the `remove X` button must instead swipe the row left. For example, the non-last-item removal test becomes:

```jsx
  describe("removing a non-last item (no modal)", () => {
    it("does not show CancelOrderModal when a non-last item is removed", async () => {
      jest.useFakeTimers();
      renderPanel({ orderIds: "2", fetchResponse: [ORDER_MULTI_ITEM] });
      await screen.findByText("Haircut");
      await act(async () => {
        swipeLeftEl(screen.getByText("Haircut"));
        jest.advanceTimersByTime(240);
      });
      expect(screen.queryByText(/cancel order\?/i)).not.toBeInTheDocument();
      jest.useRealTimers();
    });
  });
```

Apply the same swipe substitution to the last-item modal tests (swipe left on the only item → modal appears) and the "removes the item from the panel after a successful DELETE" test (swipe left on "Hair color"). Keep all non-interaction assertions unchanged. Use `jest.useFakeTimers()` / `advanceTimersByTime(240)` around each swipe and `jest.useRealTimers()` after.

(d) Add a new describe block for the quantity update:

```jsx
  describe("updateQty mutation", () => {
    it("PATCHes the line item and reflects the returned order", async () => {
      jest.useFakeTimers();

      const updatedOrder = {
        ...ORDER_SINGLE_ITEM,
        line_items: [makeItem({ id: 1, description: "Haircut", unit_qty: 2 })],
        total: { cents: 100000, currency_iso: "PHP" },
      };

      global.fetch = jest.fn()
        .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve([ORDER_SINGLE_ITEM]) })
        .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve(updatedOrder) });

      useParams.mockReturnValue({ orderIds: "1" });
      useNavigate.mockReturnValue(jest.fn());

      render(
        <QueryClientProvider client={makeQueryClient()}>
          <CareAppProvider>
            <OrderCheckoutPanel />
          </CareAppProvider>
        </QueryClientProvider>,
      );

      await screen.findByText("Haircut");

      // Open the stepper, increment, then commit via deeper swipe.
      await act(async () => {
        swipeRightEl(screen.getByText("Haircut"), 140);
        jest.advanceTimersByTime(200);
      });
      fireEvent.click(screen.getByRole("button", { name: /increase quantity/i }));
      await act(async () => {
        swipeRightEl(screen.getByText("Haircut"), 360);
        jest.advanceTimersByTime(240);
      });

      await waitFor(() => {
        const patchCall = global.fetch.mock.calls.find(([url, opts]) => opts?.method === "PATCH");
        expect(patchCall).toBeTruthy();
        expect(patchCall[0]).toBe("/api/orders/1/line_items/1");
      });

      jest.useRealTimers();
    });
  });
```

- [ ] **Step 2: Run the tests to verify the new/changed ones fail**

Run: `yarn test app/frontend/features/Chat/OrderCheckoutPanel/__tests__/index.test.jsx`
Expected: FAIL — `handleUpdateQty` / `updateQty` mutation not wired (no PATCH call); swipe-based removal not yet reachable if any wiring missing.

- [ ] **Step 3: Add the `updateQty` mutation and wire `OrderRow`**

In `app/frontend/features/Chat/OrderCheckoutPanel/index.jsx`:

Add a mutation after the existing `removeItem` mutation (after the `useMutation` block ending at line ~117):

```jsx
  const { mutate: updateQty } = useMutation({
    mutationFn: ({ orderId, itemId, unitQty }) =>
      fetch(`/api/orders/${orderId}/line_items/${itemId}`, {
        method: "PATCH",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          "X-CSRF-Token": csrfToken(),
        },
        credentials: "same-origin",
        body: JSON.stringify({ unit_qty: unitQty }),
      }).then(async (res) => {
        if (!res.ok) {
          const data = await res.json().catch(() => ({}));
          throw new Error(data.error ?? "Failed to update quantity");
        }
        return res.json();
      }),
    onSuccess: (updated) => {
      setOrders((prev) =>
        prev.map((o) => (o.id === updated.id ? updated : o)),
      );
    },
  });
```

Add a handler next to `handleRemoveItem`:

```jsx
  function handleUpdateQty(order, item, newQty) {
    updateQty({ orderId: order.id, itemId: item.id, unitQty: newQty });
  }
```

Pass it to `OrderRow` in the render:

```jsx
          <OrderRow
            key={order.id}
            order={order}
            onRemoveItem={handleRemoveItem}
            onUpdateQty={handleUpdateQty}
          />
```

- [ ] **Step 4: Run the full panel test suite to verify it passes**

Run: `yarn test app/frontend/features/Chat/OrderCheckoutPanel/`
Expected: PASS (index, LineItem, OrderRow all green).

- [ ] **Step 5: Lint the changed file**

Run: `npx eslint app/frontend/features/Chat/OrderCheckoutPanel/index.jsx app/frontend/features/Chat/OrderCheckoutPanel/__tests__/index.test.jsx`
Expected: no errors.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/OrderCheckoutPanel/index.jsx app/frontend/features/Chat/OrderCheckoutPanel/__tests__/index.test.jsx
git commit -m "✨ Wire line item quantity update mutation"
```

---

## Final verification

- [ ] **Backend:** `with-rvm bundle exec rspec spec/requests/api/orders/line_items_spec.rb` — all green.
- [ ] **Frontend:** `yarn test app/frontend/features/Chat/OrderCheckoutPanel/` — all green.
- [ ] **Lint:** `with-rvm bundle exec rubocop app/controllers/api/orders/line_items_controller.rb config/routes/api.rb` and `npx eslint app/frontend/features/Chat/OrderCheckoutPanel/` — clean.
- [ ] **Manual (touch emulation):** open a checkout with a multi-item order; swipe a line item left → it is removed (last item → cancel-order modal); swipe a core item right → stepper appears; tap +/−; deeper swipe right → order total updates. Attendant name + id show in the header.

## Notes / decisions captured from the design

- The far-swipe **is** the commit (no modal/confirm button) — only armed once qty changes.
- Quantity stepper applies to **core** items only (`service`/`product`); adjustments get swipe-left-remove only. Gating is by presence of the `onUpdateQty` prop, which `OrderRow` passes to core items only.
- The backend returns the full updated-order JSON so percentage adjustments and totals stay correct (the client can't recompute percentage adjustments).
- The old tap-select → trash interaction on `LineItem` is fully removed and replaced by swipe.
- Threshold constants (`OPEN 80`, `COMMIT 200`, `DELETE 150`, `STEPPER_OPEN 112`) are starting points; tune during manual verification.
