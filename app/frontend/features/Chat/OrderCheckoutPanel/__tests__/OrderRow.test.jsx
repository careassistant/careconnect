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

function swipeLeft(target, toX = 40) {
  act(() => fireEvent.pointerDown(target, { clientX: 300, pointerId: 1, button: 0, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerMove(target, { clientX: toX, pointerId: 1, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerUp(target, { clientX: toX, pointerId: 1, button: 0, buttons: 0, isPrimary: true }));
}

function swipeRight(target, toX) {
  act(() => fireEvent.pointerDown(target, { clientX: 30, pointerId: 1, button: 0, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerMove(target, { clientX: toX, pointerId: 1, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerUp(target, { clientX: toX, pointerId: 1, button: 0, buttons: 0, isPrimary: true }));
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
    it("calls onRemoveItem with (order, item) when a line item is swiped right", () => {
      const { props } = renderRow();
      swipeRight(screen.getByText("Haircut"), 300);
      act(() => jest.advanceTimersByTime(220));
      expect(props.onRemoveItem).toHaveBeenCalledWith(ORDER, ITEM_A);
    });
  });

  describe("qty plumbing", () => {
    it("passes onUpdateQty to core line items", () => {
      // Confirm core items get an onUpdateQty prop by verifying the stepper appears on swipe-left
      jest.useFakeTimers();
      renderRow();
      swipeLeft(screen.getByText("Haircut"), 40);
      act(() => jest.advanceTimersByTime(200));
      expect(screen.getByRole("button", { name: /increase quantity/i })).toBeInTheDocument();
      jest.useRealTimers();
    });

    it("does not pass onUpdateQty to adjustment items (no stepper)", () => {
      // Swipe left on the adjustment item — no stepper should appear
      jest.useFakeTimers();
      renderRow();
      swipeLeft(screen.getByText("Loyalty discount"), 40);
      act(() => jest.advanceTimersByTime(200));
      expect(screen.queryByRole("button", { name: /increase quantity/i })).not.toBeInTheDocument();
      jest.useRealTimers();
    });
  });
});
