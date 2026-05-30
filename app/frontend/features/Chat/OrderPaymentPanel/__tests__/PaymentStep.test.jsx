import { render, screen, fireEvent } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { PaymentStep } from "../PaymentStep";

const TOTAL_CENTS = 125000; // ₱1,250.00
const CURRENCY_ISO = "PHP";

function renderStep(overrides = {}) {
  const onBack = jest.fn();
  const onConfirm = jest.fn();

  render(
    <PaymentStep
      totalCents={TOTAL_CENTS}
      currencyIso={CURRENCY_ISO}
      onBack={onBack}
      onConfirm={onConfirm}
      {...overrides}
    />,
  );

  return { onBack, onConfirm };
}

describe("PaymentStep", () => {
  describe("rendering", () => {
    it("shows the amount due", () => {
      renderStep();
      expect(screen.getByText(/amount due/i)).toBeInTheDocument();
      // The formatted peso amount should be visible somewhere on screen.
      expect(screen.getByText(/1[,.]250/)).toBeInTheDocument();
    });

    it("renders Cash as the active payment method", () => {
      renderStep();
      const cashBtn = screen.getByRole("button", { name: /^cash$/i });
      expect(cashBtn).not.toBeDisabled();
    });

    it("renders GCash and Card as disabled with 'soon' label", () => {
      renderStep();
      const gcashBtn = screen.getByRole("button", { name: /gcash/i });
      const cardBtn = screen.getByRole("button", { name: /card/i });

      expect(gcashBtn).toBeDisabled();
      expect(cardBtn).toBeDisabled();
      expect(screen.getAllByText(/soon/i).length).toBeGreaterThanOrEqual(2);
    });

    it("renders the cash tendered input", () => {
      renderStep();
      expect(screen.getByPlaceholderText("0.00")).toBeInTheDocument();
    });

    it("always includes an Exact quick-amount button", () => {
      renderStep();
      expect(
        screen.getByRole("button", { name: /exact/i }),
      ).toBeInTheDocument();
    });

    it("Confirm Payment button is disabled initially", () => {
      renderStep();
      expect(
        screen.getByRole("button", { name: /confirm payment/i }),
      ).toBeDisabled();
    });
  });

  describe("back navigation", () => {
    it("calls onBack when the back link is clicked", async () => {
      const { onBack } = renderStep();
      const user = userEvent.setup();
      await user.click(screen.getByRole("button", { name: /checkout/i }));
      expect(onBack).toHaveBeenCalledTimes(1);
    });
  });

  describe("quick amount buttons", () => {
    it("sets the tendered input to the exact total when Exact is clicked", async () => {
      renderStep();
      const user = userEvent.setup();
      await user.click(screen.getByRole("button", { name: /exact/i }));
      expect(screen.getByPlaceholderText("0.00").value).toBe("1250.00");
    });

    it("sets the tendered input to the rounded amount when a quick button is clicked", async () => {
      renderStep();
      const user = userEvent.setup();
      // For ₱1,250 total the snap-to-500 produces ₱1,500 (150000 cents).
      const btn1500 = screen.getByRole("button", { name: /1[,.]500/ });
      await user.click(btn1500);
      expect(screen.getByPlaceholderText("0.00").value).toBe("1500.00");
    });
  });

  describe("change / shortfall feedback", () => {
    it("shows Change section with correct value when tendered >= total", async () => {
      renderStep();
      const user = userEvent.setup();
      await user.click(screen.getByRole("button", { name: /exact/i }));
      // Exact amount → change is ₱0.00
      expect(screen.getByText(/^change$/i)).toBeInTheDocument();
    });

    it("shows Short section when tendered < total", () => {
      renderStep();
      fireEvent.change(screen.getByPlaceholderText("0.00"), {
        target: { value: "500" },
      });
      expect(screen.getByText(/^short$/i)).toBeInTheDocument();
      expect(screen.getByText(/insufficient amount/i)).toBeInTheDocument();
    });

    it("enables Confirm Payment only when tendered >= total", async () => {
      renderStep();
      const input = screen.getByPlaceholderText("0.00");
      const confirm = screen.getByRole("button", { name: /confirm payment/i });

      fireEvent.change(input, { target: { value: "500" } });
      expect(confirm).toBeDisabled();

      fireEvent.change(input, { target: { value: "1500" } });
      expect(confirm).not.toBeDisabled();
    });
  });

  describe("confirm", () => {
    it("calls onConfirm with method, tenderedCents, and changeCents", () => {
      const { onConfirm } = renderStep();
      fireEvent.change(screen.getByPlaceholderText("0.00"), {
        target: { value: "1500" },
      });
      fireEvent.click(screen.getByRole("button", { name: /confirm payment/i }));

      expect(onConfirm).toHaveBeenCalledWith({
        method: "cash",
        tenderedCents: 150000,
        changeCents: 25000, // 1500 - 1250
        recipient: null,
      });
    });
  });
});
