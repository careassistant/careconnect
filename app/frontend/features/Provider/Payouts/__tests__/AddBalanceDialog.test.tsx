import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { AddBalanceDialog } from "@/features/Provider/Payouts/AddBalanceDialog";

const mockMutate = jest.fn();
jest.mock("@/features/Provider/Payouts/useCreateManualCommission", () => ({
  useCreateManualCommission: () => ({ mutate: mockMutate, isPending: false }),
}));

function renderDialog(onClose = jest.fn()) {
  return render(<AddBalanceDialog id="P9N1Q" open onClose={onClose} />);
}

describe("AddBalanceDialog", () => {
  beforeEach(() => jest.clearAllMocks());

  it("disables confirm until a positive amount and a date are entered", async () => {
    renderDialog();

    expect(screen.getByRole("button", { name: /confirm/i })).toBeDisabled();

    await userEvent.type(screen.getByLabelText(/amount/i), "18400");
    await userEvent.clear(screen.getByLabelText(/earned on/i));
    await userEvent.type(screen.getByLabelText(/earned on/i), "2026-05-31");

    expect(screen.getByRole("button", { name: /confirm/i })).toBeEnabled();
  });

  it("keeps confirm disabled for a zero amount", async () => {
    renderDialog();

    await userEvent.type(screen.getByLabelText(/amount/i), "0");

    expect(screen.getByRole("button", { name: /confirm/i })).toBeDisabled();
  });

  it("submits amount in cents, the date and the note", async () => {
    renderDialog();

    await userEvent.type(screen.getByLabelText(/amount/i), "18400");
    await userEvent.clear(screen.getByLabelText(/earned on/i));
    await userEvent.type(screen.getByLabelText(/earned on/i), "2026-05-31");
    await userEvent.type(screen.getByLabelText(/note/i), "May ledger");
    await userEvent.click(screen.getByRole("button", { name: /confirm/i }));

    expect(mockMutate).toHaveBeenCalledWith(
      { amount_cents: 1840000, earned_on: "2026-05-31", note: "May ledger" },
      expect.objectContaining({ onSuccess: expect.any(Function) }),
    );
  });

  it("closes without submitting when cancel is clicked", async () => {
    const onClose = jest.fn();
    renderDialog(onClose);

    await userEvent.click(screen.getByRole("button", { name: /cancel/i }));

    expect(onClose).toHaveBeenCalled();
    expect(mockMutate).not.toHaveBeenCalled();
  });
});
