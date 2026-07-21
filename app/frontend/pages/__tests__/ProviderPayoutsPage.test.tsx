import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { ProviderPayoutsPage } from "@/pages/ProviderPayoutsPage";

jest.mock("react-router-dom", () => ({
  ...jest.requireActual("react-router-dom"),
  useParams: () => ({ id: "P9N1Q" }),
}));

jest.mock("@/features/Provider/useProvider", () => ({
  useProviderProfile: () => ({
    data: { name: "Maria Santos", code: "P9N1Q" },
    isLoading: false,
  }),
}));

jest.mock("@/features/Provider/Payouts/useProviderPayouts", () => ({
  useProviderPayouts: () => ({
    data: {
      summary: {
        total_earned: { cents: 1840000, currency_iso: "PHP" },
        paid_out: { cents: 0, currency_iso: "PHP" },
        outstanding: { cents: 1840000, currency_iso: "PHP" },
        commissions_count: 1,
        payouts_count: 0,
        unpaid_count: 1,
        oldest_unpaid_date: "2026-05-31",
      },
      unpaid_commissions: [
        {
          code: "42",
          date: "2026-05-31",
          remaining: { cents: 1840000, currency_iso: "PHP" },
          manual: true,
          note: "May ledger",
        },
      ],
      payouts: [],
    },
    isLoading: false,
  }),
}));

jest.mock("@/components/catalyst/button", () => ({
  Button: ({
    children,
    href,
    onClick,
    disabled,
  }: {
    children: React.ReactNode;
    href?: string;
    onClick?: () => void;
    disabled?: boolean;
  }) =>
    href ? (
      <a href={href}>{children}</a>
    ) : (
      <button onClick={onClick} disabled={disabled}>
        {children}
      </button>
    ),
}));

jest.mock("@/features/Provider/Payouts/AddBalanceDialog", () => ({
  AddBalanceDialog: ({ open }: { open: boolean }) =>
    open ? <div data-testid="add-balance-dialog" /> : null,
}));

jest.mock("@/features/Provider/Payouts/ManualCommissionList", () => ({
  ManualCommissionList: () => <div data-testid="manual-commission-list" />,
}));

jest.mock("@/features/Provider/Payouts/PayOutDialog", () => ({
  PayOutDialog: () => null,
}));
jest.mock("@/features/Provider/Payouts/ProviderPayoutsSummary", () => ({
  ProviderPayoutsSummary: () => <div data-testid="summary" />,
}));
jest.mock("@/features/Provider/Payouts/ProviderPayoutsHistory", () => ({
  ProviderPayoutsHistory: () => <div data-testid="history" />,
}));

describe("ProviderPayoutsPage", () => {
  it("renders the unpaid commission list", () => {
    render(<ProviderPayoutsPage />);

    expect(screen.getByTestId("manual-commission-list")).toBeInTheDocument();
  });

  it("opens the add-balance dialog from the Add Balance button", async () => {
    render(<ProviderPayoutsPage />);

    expect(screen.queryByTestId("add-balance-dialog")).not.toBeInTheDocument();

    await userEvent.click(screen.getByRole("button", { name: /add balance/i }));

    expect(screen.getByTestId("add-balance-dialog")).toBeInTheDocument();
  });
});
