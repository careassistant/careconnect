import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { CashierBar } from "../CashierBar";

const CASHIER = {
  name: "Maria",
  state: "open",
  opening_cash: { cents: 200000, currency_iso: "PHP" },
};

function renderBar(props = {}) {
  const defaults = { cashier: CASHIER, onCheckOut: jest.fn() };
  return render(<CashierBar {...defaults} {...props} />);
}

describe("CashierBar", () => {
  beforeEach(() => jest.clearAllMocks());

  it("shows the cashier name and opening float", () => {
    renderBar();
    expect(screen.getByText(/Maria/)).toBeInTheDocument();
    expect(screen.getByText(/₱2,000\.00/)).toBeInTheDocument();
  });

  it("calls onCheckOut when the Check Out button is clicked", async () => {
    const onCheckOut = jest.fn();
    const user = userEvent.setup();
    renderBar({ onCheckOut });
    await user.click(screen.getByRole("button", { name: /check out/i }));
    expect(onCheckOut).toHaveBeenCalledTimes(1);
  });
});
