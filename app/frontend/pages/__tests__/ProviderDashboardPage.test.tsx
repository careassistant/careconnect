import { render, screen, fireEvent } from "@testing-library/react";
import { ProviderDashboardPage } from "../ProviderDashboardPage";

jest.mock("react-router-dom", () => ({
  useParams: jest.fn(() => ({ id: "P1" })),
}));

jest.mock("@/features/Provider/useProvider", () => ({
  useProviderProfile: jest.fn(),
}));

jest.mock("@/features/Provider/Earnings/useProviderEarnings", () => ({
  useProviderEarnings: jest.fn(),
}));

jest.mock("@/features/Provider/Payouts/useProviderPayouts", () => ({
  useProviderPayouts: jest.fn(),
}));

jest.mock("@/features/Provider/Earnings/ProviderEarningsCards", () => ({
  ProviderEarningsCards: (props: {
    data: unknown;
    isLoading: boolean;
    payoutSummary: unknown;
    payoutsLoading: boolean;
  }) => (
    <div
      data-testid="earnings-cards"
      data-loading={String(props.isLoading)}
      data-payouts-loading={String(props.payoutsLoading)}
      data-has-payouts={props.payoutSummary ? "true" : "false"}
    />
  ),
}));

jest.mock("@/features/Provider/Earnings/ProviderEarningsChart", () => ({
  ProviderEarningsChart: () => <div data-testid="earnings-chart" />,
}));

jest.mock("@/components/catalyst/button", () => ({
  Button: ({ children, href }: { children: React.ReactNode; href?: string }) => (
    <a href={href}>{children}</a>
  ),
}));

jest.mock("@/components/catalyst/heading", () => ({
  Heading: ({ children }: { children: React.ReactNode }) => <h1>{children}</h1>,
}));

const { useProviderProfile } = require("@/features/Provider/useProvider");
const { useProviderEarnings } = require("@/features/Provider/Earnings/useProviderEarnings");
const { useProviderPayouts } = require("@/features/Provider/Payouts/useProviderPayouts");

const PHP = (cents: number) => ({ cents, currency_iso: "PHP" });

const PROVIDER = { id: "P1", name: "Alice Cruz", code: "P-ABC" };

const EARNINGS = {
  sessions: { count: 3, avg_duration_seconds: 1800 },
  orders: { count: 3, total: PHP(60000), avg: PHP(20000) },
  invoices: { count: 3, total: PHP(60000), avg: PHP(20000) },
  commissions: { count: 3, total: PHP(24000), avg: PHP(8000) },
  daily: [],
};

const PAYOUTS = {
  summary: {
    total_earned: PHP(24000),
    paid_out: PHP(10000),
    outstanding: PHP(14000),
    commissions_count: 3,
    payouts_count: 1,
    unpaid_count: 2,
    oldest_unpaid_date: "2026-06-20",
  },
  unpaid_commissions: [],
  payouts: [],
};

beforeEach(() => {
  jest.clearAllMocks();
  useProviderProfile.mockReturnValue({ data: PROVIDER, isLoading: false });
  useProviderEarnings.mockReturnValue({ data: EARNINGS, isLoading: false });
  useProviderPayouts.mockReturnValue({ data: PAYOUTS, isLoading: false });
});

describe("ProviderDashboardPage", () => {
  it("renders provider name and code", () => {
    render(<ProviderDashboardPage />);
    expect(screen.getByText("Alice Cruz")).toBeInTheDocument();
    expect(screen.getByText("P-ABC")).toBeInTheDocument();
  });

  it("renders period toggle buttons", () => {
    render(<ProviderDashboardPage />);
    expect(screen.getByText("Today")).toBeInTheDocument();
    expect(screen.getByText("Week")).toBeInTheDocument();
    expect(screen.getByText("Month")).toBeInTheDocument();
  });

  it("passes payoutSummary to ProviderEarningsCards", () => {
    render(<ProviderDashboardPage />);
    expect(screen.getByTestId("earnings-cards")).toHaveAttribute("data-has-payouts", "true");
  });

  it("passes payoutsLoading state to ProviderEarningsCards", () => {
    useProviderPayouts.mockReturnValue({ data: undefined, isLoading: true });
    render(<ProviderDashboardPage />);
    expect(screen.getByTestId("earnings-cards")).toHaveAttribute("data-payouts-loading", "true");
  });

  it("passes undefined payoutSummary when payouts not yet loaded", () => {
    useProviderPayouts.mockReturnValue({ data: undefined, isLoading: false });
    render(<ProviderDashboardPage />);
    expect(screen.getByTestId("earnings-cards")).toHaveAttribute("data-has-payouts", "false");
  });

  it("calls useProviderEarnings with selected period on toggle", () => {
    render(<ProviderDashboardPage />);
    fireEvent.click(screen.getByText("Week"));
    expect(useProviderEarnings).toHaveBeenLastCalledWith("P1", "week");
  });

  it("renders Payouts and Working Hours nav links for the provider", () => {
    render(<ProviderDashboardPage />);
    expect(screen.getByText("Payouts").closest("a")).toHaveAttribute(
      "href",
      "/providers/P1/payouts",
    );
    expect(screen.getByText("Working Hours").closest("a")).toHaveAttribute(
      "href",
      "/providers/P1/working-hours",
    );
  });

  it("shows loading skeleton while profile is loading", () => {
    useProviderProfile.mockReturnValue({ data: undefined, isLoading: true });
    render(<ProviderDashboardPage />);
    expect(screen.queryByText("Alice Cruz")).not.toBeInTheDocument();
    expect(screen.getByTestId("earnings-cards")).toBeInTheDocument();
  });

  it("renders chart", () => {
    render(<ProviderDashboardPage />);
    expect(screen.getByTestId("earnings-chart")).toBeInTheDocument();
  });
});
