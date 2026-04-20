import { render, screen, fireEvent, within } from "@testing-library/react";
import { List } from "immutable";
import { OrderList } from "../OrderList";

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

function renderList(
  orders = new List([ORDER_1, ORDER_2]),
  onCheckout = jest.fn(),
) {
  return render(<OrderList orders={orders} onCheckout={onCheckout} />);
}

describe("OrderList", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  it("shows customer name for each order", () => {
    renderList();
    expect(screen.getByText("Mark")).toBeInTheDocument();
    expect(screen.getByText("William")).toBeInTheDocument();
  });

  it("shows receipt number for each order", () => {
    renderList();
    expect(screen.getByText("ORD-2026-0001")).toBeInTheDocument();
    expect(screen.getByText("ORD-2026-0002")).toBeInTheDocument();
  });

  it("starts with all rows unchecked and checkout button disabled", () => {
    renderList();
    expect(screen.getByRole("button", { name: "Checkout" })).toBeDisabled();
  });

  it("selects a row on click and enables checkout", () => {
    renderList();
    fireEvent.click(screen.getByText("Mark").closest("button"));
    expect(screen.getByRole("button", { name: "Checkout" })).not.toBeDisabled();
  });

  it("calls onCheckout with selected ids", () => {
    const onCheckout = jest.fn();
    renderList(undefined, onCheckout);

    fireEvent.click(screen.getByText("Mark").closest("button"));
    fireEvent.click(screen.getByRole("button", { name: "Checkout" }));

    expect(onCheckout).toHaveBeenCalled();
    const firstCallArg = onCheckout.mock.calls[0][0];
    const ids = Array.from(firstCallArg);
    expect(ids).toEqual([1]);
  });

  it("shows empty state when no orders are given", () => {
    render(<OrderList orders={new List([])} onCheckout={jest.fn()} />);
    expect(screen.getByText(/no orders to check out/i)).toBeInTheDocument();
  });
});
