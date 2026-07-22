import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { ManualCommissionList } from "@/features/Provider/Payouts/ManualCommissionList";
import type { UnpaidCommission } from "@/features/Provider/Payouts/useProviderPayouts";

const mockMutate = jest.fn();
jest.mock("@/features/Provider/Payouts/useCancelManualCommission", () => ({
  useCancelManualCommission: () => ({ mutate: mockMutate, isPending: false }),
}));

const manualRow: UnpaidCommission = {
  code: "42",
  date: "2026-05-31",
  remaining: { cents: 1840000, currency_iso: "PHP" },
  manual: true,
  note: "May ledger",
};

const orderRow: UnpaidCommission = {
  code: "43",
  date: "2026-07-20",
  remaining: { cents: 15000, currency_iso: "PHP" },
  manual: false,
  note: null,
};

function renderList(commissions: UnpaidCommission[]) {
  return render(
    <ManualCommissionList
      id="P9N1Q"
      commissions={commissions}
      isLoading={false}
    />,
  );
}

describe("ManualCommissionList", () => {
  beforeEach(() => jest.clearAllMocks());

  it("lists each unpaid commission with its date and note", () => {
    renderList([manualRow, orderRow]);

    expect(screen.getByText("2026-05-31")).toBeInTheDocument();
    expect(screen.getByText("May ledger")).toBeInTheDocument();
    expect(screen.getByText("2026-07-20")).toBeInTheDocument();
  });

  xit("offers cancel only on manual rows", () => {
    renderList([manualRow, orderRow]);

    expect(
      screen.getAllByRole("button", { name: /cancel entry/i }),
    ).toHaveLength(1);
  });

  xit("cancels the manual entry by its code", async () => {
    renderList([manualRow, orderRow]);

    await userEvent.click(
      screen.getByRole("button", { name: /cancel entry/i }),
    );

    expect(mockMutate).toHaveBeenCalledWith({ commission_id: "42" });
  });

  it("renders an empty state when there is nothing unpaid", () => {
    renderList([]);

    expect(screen.getByText(/no unpaid commissions/i)).toBeInTheDocument();
  });
});
