import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { CheckoutModal } from "../CheckoutModal";

const CASHIER = {
  opening_cash: { cents: 200000, currency_iso: "PHP" },
  invoices_total: { cents: 120000, currency_iso: "PHP" },
};

function renderModal(props = {}) {
  const defaults = { cashier: CASHIER, onCheckout: jest.fn(), onDismiss: jest.fn() };
  return render(<CheckoutModal {...defaults} {...props} />);
}

describe("CheckoutModal", () => {
  beforeEach(() => jest.clearAllMocks());

  it("shows the expected drawer as opening + invoices total", () => {
    renderModal();
    // 200000 + 120000 = 320000 cents => ₱3,200.00
    expect(screen.getByText(/₱3,200\.00/)).toBeInTheDocument();
  });

  it("calls onCheckout with the counted closing cash in cents", async () => {
    const onCheckout = jest.fn();
    const user = userEvent.setup();
    renderModal({ onCheckout });
    await user.type(screen.getByLabelText(/counted closing/i), "3200");
    await user.click(screen.getByRole("button", { name: /check out/i }));
    expect(onCheckout).toHaveBeenCalledWith(320000);
  });

  it("calls onDismiss when Cancel is clicked", async () => {
    const onDismiss = jest.fn();
    const user = userEvent.setup();
    renderModal({ onDismiss });
    await user.click(screen.getByRole("button", { name: /cancel/i }));
    expect(onDismiss).toHaveBeenCalledTimes(1);
  });

  it("disables Check Out for a negative count", async () => {
    const user = userEvent.setup();
    renderModal();
    await user.type(screen.getByLabelText(/counted closing/i), "-50");
    expect(screen.getByRole("button", { name: /check out/i })).toBeDisabled();
  });
});
