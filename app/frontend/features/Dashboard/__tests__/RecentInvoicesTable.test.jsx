import { render, screen, waitFor, fireEvent } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { RecentInvoicesTable } from "../RecentInvoicesTable";

function makeWrapper() {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return ({ children }) => (
    <QueryClientProvider client={qc}>{children}</QueryClientProvider>
  );
}

function makeInvoice(n) {
  return {
    id: `I-${n}`,
    receipt_number: `INV-00${n}`,
    recipient: { name: `Customer ${n}` },
    total: { cents: n * 1000, currency_iso: "PHP" },
    created_at: new Date(Date.now() - n * 3600000).toISOString(),
    status: "paid",
  };
}

const PAGE_1 = Array.from({ length: 10 }, (_, i) => makeInvoice(i + 1));
const PAGE_2 = [makeInvoice(11)];

beforeEach(() => {
  global.fetch = jest.fn();
  document.head.innerHTML = '<meta name="csrf-token" content="tok">';
});

describe("RecentInvoicesTable", () => {
  it("renders invoice rows from the first page", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => PAGE_1 });
    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    await waitFor(() => expect(screen.getByText("INV-001")).toBeInTheDocument());
    expect(screen.getByText("Customer 1")).toBeInTheDocument();
    expect(screen.getByText("₱10.00")).toBeInTheDocument();
  });

  it("shows Load more when first page is full (10 items)", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => PAGE_1 });
    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    await waitFor(() => screen.getByText("Load more"));
  });

  it("hides Load more when page has fewer than 10 items", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => PAGE_2 });
    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    await waitFor(() => screen.getByText("INV-0011"));
    expect(screen.queryByText("Load more")).not.toBeInTheDocument();
  });

  it("fetches next page when Load more is clicked", async () => {
    global.fetch
      .mockResolvedValueOnce({ ok: true, json: async () => PAGE_1 })
      .mockResolvedValueOnce({ ok: true, json: async () => PAGE_2 });

    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    await waitFor(() => screen.getByText("Load more"));
    fireEvent.click(screen.getByText("Load more"));
    await waitFor(() => screen.getByText("INV-0011"));
  });

  it("calls onPeriodChange when dropdown changes", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => [] });
    const onPeriodChange = jest.fn();
    render(
      <RecentInvoicesTable period="week" onPeriodChange={onPeriodChange} />,
      { wrapper: makeWrapper() }
    );

    await waitFor(() => screen.getByRole("combobox"));
    fireEvent.change(screen.getByRole("combobox"), { target: { value: "month" } });
    expect(onPeriodChange).toHaveBeenCalledWith("month");
  });

  it("shows skeleton rows while loading", () => {
    global.fetch.mockReturnValue(new Promise(() => {}));
    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    expect(document.querySelectorAll(".animate-pulse").length).toBeGreaterThan(0);
  });

  it("shows empty state when no invoices returned", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => [] });
    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    await waitFor(() =>
      expect(screen.getByText(/No invoices found/)).toBeInTheDocument()
    );
  });

  it("applies animate-spin-border-red-shimmering on error", async () => {
    global.fetch.mockResolvedValueOnce({ ok: false, status: 500, json: async () => ({}) });
    const { container } = render(
      <RecentInvoicesTable period="week" onPeriodChange={() => {}} />,
      { wrapper: makeWrapper() }
    );

    await waitFor(() => screen.getByText(/Failed to load invoices/));
    expect(container.firstChild).toHaveClass("animate-spin-border-red-shimmering");
  });
});
