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

function swipeLeft(target, toX = 40) {
  act(() =>
    fireEvent.pointerDown(target, {
      clientX: 300,
      pointerId: 1,
      button: 0,
      buttons: 1,
      isPrimary: true,
    }),
  );
  act(() =>
    fireEvent.pointerMove(target, {
      clientX: toX,
      pointerId: 1,
      buttons: 1,
      isPrimary: true,
    }),
  );
  act(() =>
    fireEvent.pointerUp(target, {
      clientX: toX,
      pointerId: 1,
      button: 0,
      buttons: 0,
      isPrimary: true,
    }),
  );
}

function swipeRight(target, toX = 320) {
  act(() =>
    fireEvent.pointerDown(target, {
      clientX: 30,
      pointerId: 1,
      button: 0,
      buttons: 1,
      isPrimary: true,
    }),
  );
  act(() =>
    fireEvent.pointerMove(target, {
      clientX: toX,
      pointerId: 1,
      buttons: 1,
      isPrimary: true,
    }),
  );
  act(() =>
    fireEvent.pointerUp(target, {
      clientX: toX,
      pointerId: 1,
      button: 0,
      buttons: 0,
      isPrimary: true,
    }),
  );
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

  describe("swipe right → remove", () => {
    it("calls onRemove after swiping right past the threshold", () => {
      const { props } = renderItem();
      swipeRight(screen.getByText("Haircut"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onRemove).toHaveBeenCalledTimes(1);
    });
  });

  describe("swipe left → qty stepper (core items)", () => {
    it("reveals the stepper after swiping left past the open threshold", () => {
      renderItem();
      swipeLeft(screen.getByText("Haircut"), 40);
      act(() => jest.advanceTimersByTime(200));
      expect(
        screen.getByRole("button", { name: /increase quantity/i }),
      ).toBeInTheDocument();
      expect(
        screen.getByRole("button", { name: /decrease quantity/i }),
      ).toBeInTheDocument();
    });

    it("disables the decrement button at qty 1", () => {
      renderItem();
      swipeLeft(screen.getByText("Haircut"), 40);
      act(() => jest.advanceTimersByTime(200));
      expect(
        screen.getByRole("button", { name: /decrease quantity/i }),
      ).toBeDisabled();
    });

    it("commits the new qty via onUpdateQty when clicking outside after a change", () => {
      const { props } = renderItem();
      // Open the stepper
      swipeLeft(screen.getByText("Haircut"), 40);
      act(() => jest.advanceTimersByTime(200));
      // Increment to 2
      fireEvent.click(
        screen.getByRole("button", { name: /increase quantity/i }),
      );
      // Clicking outside commits and closes
      act(() => fireEvent.mouseDown(document.body));
      expect(props.onUpdateQty).toHaveBeenCalledWith(2);
    });

    it("closes the stepper after clicking outside", () => {
      renderItem();
      swipeLeft(screen.getByText("Haircut"), 40);
      act(() => jest.advanceTimersByTime(200));
      act(() => fireEvent.mouseDown(document.body));
      expect(
        screen.queryByRole("button", { name: /increase quantity/i }),
      ).not.toBeInTheDocument();
    });

    it("does not commit when qty is unchanged and clicking outside", () => {
      const { props } = renderItem();
      swipeLeft(screen.getByText("Haircut"), 40);
      act(() => jest.advanceTimersByTime(200));
      act(() => fireEvent.mouseDown(document.body));
      expect(props.onUpdateQty).not.toHaveBeenCalled();
    });
  });

  describe("swipe affordance hints", () => {
    it("shows both a remove hint and a qty hint for editable core items", () => {
      renderItem();
      expect(screen.getByTestId("swipe-hint-remove")).toBeInTheDocument();
      expect(screen.getByTestId("swipe-hint-qty")).toBeInTheDocument();
    });

    it("omits the qty hint for non-editable items", () => {
      renderItem({
        item: ITEM_CREDIT,
        isAdjustment: true,
        onUpdateQty: undefined,
      });
      expect(screen.getByTestId("swipe-hint-remove")).toBeInTheDocument();
      expect(screen.queryByTestId("swipe-hint-qty")).not.toBeInTheDocument();
    });
  });

  describe("adjustment / non-core items", () => {
    it("renders no stepper when onUpdateQty is not provided", () => {
      renderItem({
        item: ITEM_CREDIT,
        isAdjustment: true,
        onUpdateQty: undefined,
      });
      swipeLeft(screen.getByText("Discount"), 40);
      act(() => jest.advanceTimersByTime(200));
      expect(
        screen.queryByRole("button", { name: /increase quantity/i }),
      ).not.toBeInTheDocument();
    });

    it("still allows swipe-right remove for adjustment items", () => {
      const { props } = renderItem({
        item: ITEM_CREDIT,
        isAdjustment: true,
        onUpdateQty: undefined,
      });
      swipeRight(screen.getByText("Discount"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onRemove).toHaveBeenCalledTimes(1);
    });
  });
});
