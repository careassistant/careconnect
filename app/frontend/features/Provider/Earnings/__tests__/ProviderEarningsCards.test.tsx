import { render, screen } from "@testing-library/react";
import { ProviderEarningsCards } from "../ProviderEarningsCards";
import type { ProviderEarnings } from "../useProviderEarnings";

const PHP = (cents: number) => ({ cents, currency_iso: "PHP" });

const EARNINGS: ProviderEarnings = {
  sessions: { count: 8, avg_duration_seconds: 3600 },
  orders: { count: 8, total: PHP(800000), avg: PHP(100000) },
  invoices: { count: 6, total: PHP(600000), avg: PHP(100000) },
  commissions: { count: 6, total: PHP(120000), avg: PHP(20000) },
  daily: [],
};

describe("ProviderEarningsCards", () => {
  it("renders count for each section", () => {
    render(<ProviderEarningsCards data={EARNINGS} isLoading={false} />);

    const counts = screen.getAllByText("8");
    expect(counts.length).toBeGreaterThanOrEqual(2); // sessions and orders both = 8

    const sixCounts = screen.getAllByText("6");
    expect(sixCounts.length).toBeGreaterThanOrEqual(2); // invoices and commissions both = 6
  });

  it("renders formatted money totals", () => {
    render(<ProviderEarningsCards data={EARNINGS} isLoading={false} />);

    expect(screen.getByText("₱8,000.00")).toBeInTheDocument();
    expect(screen.getByText("₱1,200.00")).toBeInTheDocument();
  });

  it("formats session avg duration", () => {
    render(<ProviderEarningsCards data={EARNINGS} isLoading={false} />);

    expect(screen.getByText("1h 0m")).toBeInTheDocument();
  });

  it("shows loading placeholder when isLoading", () => {
    render(<ProviderEarningsCards data={undefined} isLoading={true} />);

    const dashes = screen.getAllByText("—");
    expect(dashes.length).toBeGreaterThan(0);
  });
});
