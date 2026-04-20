import { render, screen, fireEvent } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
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

function renderItem(props = {}) {
  const defaults = {
    item: ITEM_DEBIT,
    onRemove: jest.fn(),
  };
  return render(<LineItem {...defaults} {...props} />);
}

describe("LineItem", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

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

    it("does not render a qty multiplier when unit_qty is 1", () => {
      renderItem();
      expect(screen.queryByText(/×/)).not.toBeInTheDocument();
    });

    it("renders percentage_display when present", () => {
      renderItem({ item: { ...ITEM_DEBIT, percentage_display: "10%" } });
      expect(screen.getByText(/10%/)).toBeInTheDocument();
    });

    it("does not render percentage_display when absent", () => {
      renderItem();
      expect(screen.queryByText(/%/)).not.toBeInTheDocument();
    });
  });

  describe("credit items", () => {
    it("renders the description for a credit item", () => {
      renderItem({ item: ITEM_CREDIT });
      expect(screen.getByText("Discount")).toBeInTheDocument();
    });

    it("prefixes the price with a minus sign for credit items", () => {
      renderItem({ item: ITEM_CREDIT });
      expect(screen.getByText(/−/)).toBeInTheDocument();
    });
  });

  describe("selection state", () => {
    it("does not show the trash button when unselected (initial state)", () => {
      renderItem();
      expect(
        screen.queryByRole("button", { name: /remove/i }),
      ).not.toBeInTheDocument();
    });

    it("shows the trash button after clicking the row", async () => {
      const user = userEvent.setup();
      renderItem();
      await user.click(screen.getByText("Haircut"));
      expect(
        screen.getByRole("button", { name: /remove haircut/i }),
      ).toBeInTheDocument();
    });

    it("hides the trash button after clicking the row a second time", async () => {
      const user = userEvent.setup();
      renderItem();
      await user.click(screen.getByText("Haircut"));
      expect(
        screen.getByRole("button", { name: /remove haircut/i }),
      ).toBeInTheDocument();

      await user.click(screen.getByText("Haircut"));
      expect(
        screen.queryByRole("button", { name: /remove haircut/i }),
      ).not.toBeInTheDocument();
    });

    it("deselects (hides trash) when clicking outside the row", async () => {
      const user = userEvent.setup();
      renderItem();
      await user.click(screen.getByText("Haircut"));
      expect(
        screen.getByRole("button", { name: /remove haircut/i }),
      ).toBeInTheDocument();

      fireEvent.mouseDown(document.body);
      expect(
        screen.queryByRole("button", { name: /remove haircut/i }),
      ).not.toBeInTheDocument();
    });

    it("does not deselect when clicking inside the row", async () => {
      const user = userEvent.setup();
      renderItem();
      await user.click(screen.getByText("Haircut"));
      // The useClickOutside handler checks !ref.current.contains(e.target),
      // so clicking a child of the row must not deselect it.
      const row = screen.getByText("Haircut").closest("[role='button']");
      fireEvent.mouseDown(row);
      expect(
        screen.getByRole("button", { name: /remove haircut/i }),
      ).toBeInTheDocument();
    });
  });

  describe("interactions", () => {
    it("calls onRemove when the trash button is clicked", async () => {
      const onRemove = jest.fn();
      const user = userEvent.setup();
      renderItem({ onRemove });
      // Select the row first to reveal the trash button.
      await user.click(screen.getByText("Haircut"));
      await user.click(screen.getByRole("button", { name: /remove haircut/i }));
      expect(onRemove).toHaveBeenCalledTimes(1);
    });

    it("does not propagate to the row when the trash button is clicked", async () => {
      const user = userEvent.setup();
      renderItem();
      await user.click(screen.getByText("Haircut"));
      // Trash button uses e.stopPropagation(), so clicking it must not toggle
      // selection off — the row's onClick must not fire.
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }));
      // Trash button is still visible (row click did not fire and toggle it off).
      expect(
        screen.getByRole("button", { name: /remove haircut/i }),
      ).toBeInTheDocument();
    });

    it("selects the row when Enter is pressed on it", () => {
      renderItem();
      fireEvent.keyDown(screen.getByText("Haircut"), { key: "Enter" });
      expect(
        screen.getByRole("button", { name: /remove haircut/i }),
      ).toBeInTheDocument();
    });

    it("does not toggle selection when a non-Enter key is pressed on the row", () => {
      renderItem();
      fireEvent.keyDown(screen.getByText("Haircut"), { key: "Space" });
      expect(
        screen.queryByRole("button", { name: /remove haircut/i }),
      ).not.toBeInTheDocument();
    });
  });
});
