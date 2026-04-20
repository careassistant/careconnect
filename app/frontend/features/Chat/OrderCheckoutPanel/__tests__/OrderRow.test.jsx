import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { OrderRow } from "../OrderRow";

const ITEM_A = {
  id: 101,
  description: "Haircut",
  amount: { cents: 50000, currency_iso: "PHP" },
  unit_qty: 1,
  direction: "debit",
  percentage_display: null,
};

const ITEM_B = {
  id: 102,
  description: "Hair color",
  amount: { cents: 120000, currency_iso: "PHP" },
  unit_qty: 1,
  direction: "debit",
  percentage_display: null,
};

const ORDER = {
  id: 1,
  receipt_number: "ORD-2026-0001",
  customer: { name: "John Smith" },
  line_items: [ITEM_A, ITEM_B],
  total: { cents: 170000, currency_iso: "PHP" },
};

function renderRow(props = {}) {
  const defaults = {
    order: ORDER,
    onRemoveItem: jest.fn(),
  };
  return render(<OrderRow {...defaults} {...props} />);
}

describe("OrderRow", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  describe("rendering", () => {
    it("renders the customer name", () => {
      renderRow();
      expect(screen.getByText("John Smith")).toBeInTheDocument();
    });

    it("renders the receipt number", () => {
      renderRow();
      expect(screen.getByText("ORD-2026-0001")).toBeInTheDocument();
    });

    it("renders one LineItem row per line_item", () => {
      renderRow();
      expect(screen.getByText("Haircut")).toBeInTheDocument();
      expect(screen.getByText("Hair color")).toBeInTheDocument();
    });

    it("shows 'No line items' when line_items is empty", () => {
      renderRow({ order: { ...ORDER, line_items: [] } });
      expect(screen.getByText(/no line items/i)).toBeInTheDocument();
    });

    it("shows 'No line items' when line_items is undefined", () => {
      renderRow({ order: { ...ORDER, line_items: undefined } });
      expect(screen.getByText(/no line items/i)).toBeInTheDocument();
    });

    it("shows a dash when customer name is missing", () => {
      renderRow({ order: { ...ORDER, customer: undefined } });
      expect(screen.getByText("—")).toBeInTheDocument();
    });
  });

  describe("interactions", () => {
    it("calls onRemoveItem with (order, item) when a LineItem trash button is clicked", async () => {
      const onRemoveItem = jest.fn();
      const user = userEvent.setup();
      renderRow({ onRemoveItem });
      // Select the row first to reveal the trash button.
      await user.click(screen.getByText("Haircut"));
      await user.click(screen.getByRole("button", { name: /remove haircut/i }));
      expect(onRemoveItem).toHaveBeenCalledWith(ORDER, ITEM_A);
    });
  });
});
