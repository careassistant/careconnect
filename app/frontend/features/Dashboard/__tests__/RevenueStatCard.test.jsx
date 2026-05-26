import { render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { RevenueStatCard } from "../RevenueStatCard";

function makeWrapper() {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return ({ children }) => (
    <QueryClientProvider client={qc}>{children}</QueryClientProvider>
  );
}

const SUMMARY = {
  today_revenue: { cents: 150000, currency_iso: "PHP" },
  trailing_7day_avg: { cents: 120000, currency_iso: "PHP" },
  trailing_7day_delta_pct: 25.0,
  same_weekday_4week_avg: { cents: 135000, currency_iso: "PHP" },
  same_weekday_4week_delta_pct: null,
};

beforeEach(() => {
  global.fetch = jest.fn();
  document.head.innerHTML = '<meta name="csrf-token" content="tok">';
});

describe("RevenueStatCard", () => {
  it("renders formatted money values after load", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => SUMMARY });
    render(<RevenueStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => expect(screen.getByText("₱1,500.00")).toBeInTheDocument());
    expect(screen.getByText("₱1,200.00")).toBeInTheDocument();
    expect(screen.getByText("₱1,350.00")).toBeInTheDocument();
  });

  it("shows ↑ delta for positive and – for null", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => SUMMARY });
    render(<RevenueStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => screen.getByText("↑ 25%"));
    expect(screen.getByText("–")).toBeInTheDocument();
  });

  it("applies animate-spin-border-success-shimmering while loading", () => {
    global.fetch.mockReturnValue(new Promise(() => {}));
    const { container } = render(<RevenueStatCard />, { wrapper: makeWrapper() });
    expect(container.firstChild).toHaveClass("animate-spin-border-success-shimmering");
  });

  it("applies animate-spin-border-red-shimmering on error", async () => {
    global.fetch.mockResolvedValueOnce({ ok: false, status: 500, json: async () => ({}) });
    const { container } = render(<RevenueStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => screen.getByText(/Failed to load revenue/));
    expect(container.firstChild).toHaveClass("animate-spin-border-red-shimmering");
  });
});
