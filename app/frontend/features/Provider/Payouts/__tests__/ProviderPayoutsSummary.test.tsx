import { render, screen } from "@testing-library/react";
import { ProviderPayoutsSummary } from "../ProviderPayoutsSummary";
import type { PayoutSummary } from "../useProviderPayouts";

const PHP = (cents: number) => ({ cents, currency_iso: "PHP" });

const SUMMARY: PayoutSummary = {
  total_earned: PHP(1245000),
  paid_out: PHP(900000),
  outstanding: PHP(345000),
  commissions_count: 142,
  payouts_count: 8,
  unpaid_count: 23,
  oldest_unpaid_date: "2026-06-02",
};

describe("ProviderPayoutsSummary", () => {
  it("renders the three money figures", () => {
    render(<ProviderPayoutsSummary summary={SUMMARY} isLoading={false} />);

    expect(screen.getByText("₱12,450.00")).toBeInTheDocument();
    expect(screen.getByText("₱9,000.00")).toBeInTheDocument();
    expect(screen.getByText("₱3,450.00")).toBeInTheDocument();
  });

  it("shows the oldest unpaid caption", () => {
    render(<ProviderPayoutsSummary summary={SUMMARY} isLoading={false} />);
    expect(screen.getByText("23 unpaid · oldest 2026-06-02")).toBeInTheDocument();
  });

  it("shows loading placeholders", () => {
    render(<ProviderPayoutsSummary summary={undefined} isLoading={true} />);
    expect(screen.getAllByText("—").length).toBeGreaterThan(0);
  });
});
