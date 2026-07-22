import { render, screen, fireEvent } from "@testing-library/react";
import { PayOutDialog } from "../PayOutDialog";

const mockMutate = jest.fn();
jest.mock("@/features/Provider/Payouts/useCreatePayout", () => ({
  useCreatePayout: () => ({ mutate: mockMutate, isPending: false }),
}));

const PHP = (cents: number) => ({ cents, currency_iso: "PHP" });

const UNPAID = [
  {
    code: "C-901",
    date: "2026-06-02",
    remaining: PHP(50000),
    manual: false,
    note: null,
  },
  {
    code: "C-905",
    date: "2026-06-03",
    remaining: PHP(50000),
    manual: false,
    note: null,
  },
];

function setup(props = {}) {
  return render(
    <PayOutDialog
      id={7}
      open={true}
      onClose={jest.fn()}
      outstanding={PHP(100000)}
      unpaidCommissions={UNPAID}
      {...props}
    />,
  );
}

describe("PayOutDialog", () => {
  beforeEach(() => {
    mockMutate.mockClear();
  });

  it("shows the outstanding amount", () => {
    setup();
    expect(screen.getByText("₱1,000.00")).toBeInTheDocument();
  });

  it("previews oldest-first allocation when an amount is entered", () => {
    setup();
    fireEvent.change(screen.getByLabelText("Amount to pay"), {
      target: { value: "700" },
    });

    expect(screen.getByText(/C-901 · 2026-06-02/)).toBeInTheDocument();
    expect(screen.getByText(/₱500.00 · full/)).toBeInTheDocument();
    expect(screen.getByText(/₱200.00 · partial/)).toBeInTheDocument();
  });

  it("disables Confirm when amount exceeds outstanding", () => {
    setup();
    fireEvent.change(screen.getByLabelText("Amount to pay"), {
      target: { value: "2000" },
    });
    expect(screen.getByText("Confirm")).toBeDisabled();
  });

  it("submits a cash payout for the entered amount", () => {
    setup();
    fireEvent.change(screen.getByLabelText("Amount to pay"), {
      target: { value: "700" },
    });
    fireEvent.click(screen.getByText("Confirm"));

    expect(mockMutate).toHaveBeenCalledWith(
      { amount_cents: 70000, method: "cash" },
      expect.objectContaining({ onSuccess: expect.any(Function) }),
    );
  });
});
