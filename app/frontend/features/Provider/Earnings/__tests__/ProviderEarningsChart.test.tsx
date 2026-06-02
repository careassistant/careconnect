import { render, screen } from "@testing-library/react";
import { ProviderEarningsChart } from "../ProviderEarningsChart";

const DAILY = [
  { date: "2026-06-01", sessions: 3, orders: 3, commission_cents: 45000 },
  { date: "2026-06-02", sessions: 2, orders: 2, commission_cents: 30000 },
];

jest.mock("recharts", () => {
  const React = require("react");
  const names = [
    "ComposedChart", "Bar", "Line", "XAxis", "YAxis",
    "Tooltip", "Legend", "ResponsiveContainer",
  ];
  return Object.fromEntries(
    names.map((n) => [n, ({ children }: { children?: React.ReactNode }) => <div data-testid={n}>{children}</div>])
  );
});

describe("ProviderEarningsChart", () => {
  it("renders the chart when daily data is provided", () => {
    render(<ProviderEarningsChart daily={DAILY} isLoading={false} />);

    expect(screen.getByText("Daily Breakdown")).toBeInTheDocument();
    expect(screen.getByTestId("ComposedChart")).toBeInTheDocument();
  });

  it("shows no data message when daily is empty", () => {
    render(<ProviderEarningsChart daily={[]} isLoading={false} />);

    expect(screen.getByText("No data for this period")).toBeInTheDocument();
  });

  it("shows loading state", () => {
    const { container } = render(
      <ProviderEarningsChart daily={[]} isLoading={true} />
    );

    expect(container.firstChild).toHaveClass("animate-spin-border-success-shimmering");
  });
});
