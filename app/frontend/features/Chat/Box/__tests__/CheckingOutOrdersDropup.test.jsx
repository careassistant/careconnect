import { render, screen, fireEvent, within } from "@testing-library/react";
import { List } from "immutable";
import { CheckingOutOrdersDropup } from "../CheckingOutOrdersDropup";

// react-router-dom uses TextEncoder which jsdom doesn't provide; mock the
// hooks the component actually needs so the test suite can run.
jest.mock("react-router-dom", () => ({
  useParams: jest.fn(() => ({ orderIds: undefined })),
  useNavigate: jest.fn(() => jest.fn()),
}));

const ORDER_1 = {
  id: 1,
  receipt_number: "ORD-2026-0001",
  status: "checking_out",
  total: { cents: 20000, currency_iso: "PHP" },
  customer: { name: "Mark", customer_code: "C8ELZ" },
  attendant: { name: "Theo" },
};

const ORDER_2 = {
  id: 2,
  receipt_number: "ORD-2026-0002",
  status: "checking_out",
  total: { cents: 40000, currency_iso: "PHP" },
  customer: { name: "William", customer_code: "CXXJ2" },
  attendant: { name: "Perry" },
};

function renderDropup(orders = new List([ORDER_1, ORDER_2]), onCheckout = jest.fn()) {
  return render(<CheckingOutOrdersDropup orders={orders} onCheckout={onCheckout} />);
}

function clickRow(customerName) {
  fireEvent.click(screen.getByText(customerName).closest("button"));
}

function checkoutButton() {
  return screen.getByRole("button", { name: "Checkout" });
}

function footerTotal() {
  return within(checkoutButton().parentElement).queryByText(/\d+\.\d{2}/);
}

describe("CheckingOutOrdersDropup", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  describe("rendering", () => {
    it("shows the order count in the header", () => {
      renderDropup();
      expect(screen.getByText("2")).toBeInTheDocument();
    });

    it("shows customer name for each order", () => {
      renderDropup();
      expect(screen.getByText("Mark")).toBeInTheDocument();
      expect(screen.getByText("William")).toBeInTheDocument();
    });

    it("shows receipt number for each order", () => {
      renderDropup();
      expect(screen.getByText("ORD-2026-0001")).toBeInTheDocument();
      expect(screen.getByText("ORD-2026-0002")).toBeInTheDocument();
    });

    it("shows formatted total for each order", () => {
      renderDropup();
      expect(screen.getByText(/200\.00/)).toBeInTheDocument();
      expect(screen.getByText(/400\.00/)).toBeInTheDocument();
    });

    it("renders a checkout button", () => {
      renderDropup();
      expect(checkoutButton()).toBeInTheDocument();
    });
  });

  describe("checkout button state", () => {
    it("is disabled when no orders are selected", () => {
      renderDropup();
      expect(checkoutButton()).toBeDisabled();
    });

    it("is enabled after selecting one order", () => {
      renderDropup();
      clickRow("Mark");
      expect(checkoutButton()).not.toBeDisabled();
    });

    it("becomes disabled again after deselecting the only selected order", () => {
      renderDropup();
      clickRow("Mark");
      clickRow("Mark");
      expect(checkoutButton()).toBeDisabled();
    });

    it("shows no footer total when nothing is selected", () => {
      renderDropup();
      expect(footerTotal()).not.toBeInTheDocument();
    });

    it("shows the selected order total in the footer", () => {
      renderDropup();
      clickRow("Mark");
      expect(footerTotal()).toBeInTheDocument();
      expect(footerTotal()).toHaveTextContent("200.00");
    });

    it("shows summed total when multiple orders are selected", () => {
      renderDropup();
      clickRow("Mark");
      clickRow("William");
      // 200.00 + 400.00 = 600.00
      expect(footerTotal()).toHaveTextContent("600.00");
    });

    it("updates footer total after deselecting an order", () => {
      renderDropup();
      clickRow("Mark");
      clickRow("William");
      clickRow("Mark");
      // only William remains: 400.00
      expect(footerTotal()).toHaveTextContent("400.00");
    });
  });

  describe("checkout action", () => {
    it("calls onCheckout with the set of selected order ids", () => {
      const onCheckout = jest.fn();
      renderDropup(new List([ORDER_1, ORDER_2]), onCheckout);

      clickRow("Mark");
      fireEvent.click(checkoutButton());

      expect(onCheckout).toHaveBeenCalledWith(new Set([1]));
    });

    it("calls onCheckout with multiple selected ids", () => {
      const onCheckout = jest.fn();
      renderDropup(new List([ORDER_1, ORDER_2]), onCheckout);

      clickRow("Mark");
      clickRow("William");
      fireEvent.click(checkoutButton());

      expect(onCheckout).toHaveBeenCalledWith(new Set([1, 2]));
    });

    it("does not call onCheckout when button is disabled", () => {
      const onCheckout = jest.fn();
      renderDropup(new List([ORDER_1, ORDER_2]), onCheckout);

      fireEvent.click(checkoutButton());

      expect(onCheckout).not.toHaveBeenCalled();
    });
  });

  describe("with a single order", () => {
    it("shows count of 1 in the header", () => {
      renderDropup(new List([ORDER_1]));
      expect(screen.getByText("1")).toBeInTheDocument();
    });

    it("enables checkout after selecting the only order", () => {
      renderDropup(new List([ORDER_1]));
      clickRow("Mark");
      expect(checkoutButton()).not.toBeDisabled();
    });
  });
});
