import { render, screen, waitFor, fireEvent } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { SessionsStatCard } from "../SessionsStatCard";

function makeWrapper() {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return ({ children }) => (
    <QueryClientProvider client={qc}>{children}</QueryClientProvider>
  );
}

const SUMMARY = {
  today_occurred: 12,
  today_cancelled: 3,
  cancellation_ratio: 20.0,
  avg_duration_seconds: 2700,
  trailing_7day_avg_occurred: 10.0,
  trailing_7day_occurred_delta_pct: 20.0,
  same_weekday_4week_avg_occurred: 11.0,
  same_weekday_4week_occurred_delta_pct: null,
};

beforeEach(() => {
  global.fetch = jest.fn();
  document.head.innerHTML = '<meta name="csrf-token" content="tok">';
});

describe("SessionsStatCard", () => {
  it("renders occurred, cancelled, ratio, avg duration after load", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => SUMMARY });
    render(<SessionsStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => expect(screen.getByText("12")).toBeInTheDocument());
    expect(screen.getByText("3")).toBeInTheDocument();
    expect(screen.getByText(/20%\s*ratio/)).toBeInTheDocument();
    expect(screen.getByText("45m")).toBeInTheDocument();
  });

  it("shows positive delta as ↑ in green", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => SUMMARY });
    render(<SessionsStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => screen.getByText("↑ 20%"));
    expect(screen.getByText("↑ 20%")).toHaveClass("text-green-600");
  });

  it("shows – for null delta", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => SUMMARY });
    render(<SessionsStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => screen.getByText("12"));
    expect(screen.getByText("–")).toBeInTheDocument();
  });

  it("applies animate-spin-border-success-shimmering while loading", () => {
    global.fetch.mockReturnValue(new Promise(() => {}));
    const { container } = render(<SessionsStatCard />, { wrapper: makeWrapper() });
    expect(container.firstChild).toHaveClass("animate-spin-border-success-shimmering");
  });

  it("applies animate-spin-border-red-shimmering and shows retry on error", async () => {
    global.fetch.mockResolvedValueOnce({ ok: false, status: 500, json: async () => ({}) });
    const { container } = render(<SessionsStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => screen.getByText(/Failed to load sessions/));
    expect(container.firstChild).toHaveClass("animate-spin-border-red-shimmering");
    expect(screen.getByRole("button", { name: /retry/i })).toBeInTheDocument();
  });
});
