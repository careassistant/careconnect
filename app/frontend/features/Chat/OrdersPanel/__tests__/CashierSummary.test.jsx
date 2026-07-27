import { render, screen, fireEvent, act, waitFor } from "@testing-library/react";
import { useEffect } from "react";
import { MemoryRouter, Routes, Route } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { CashierSummary } from "../CashierSummary";
import { mockSubscription } from "@rails/actioncable";

const CASHIER = {
  name: "Terminal A",
  invoices_total: { cents: 999999, currency_iso: "PHP" }, // intentionally differs from invoice sum
  opening_cash: { cents: 50000, currency_iso: "PHP" },
};

const INVOICE_A = {
  id: 1,
  receipt_number: "OR-2026-001",
  total: { cents: 60000, currency_iso: "PHP" },
  recipient: { name: "Alice" },
};

const INVOICE_B = {
  id: 2,
  receipt_number: "OR-2026-002",
  total: { cents: 65000, currency_iso: "PHP" },
  recipient: { name: "Bob" },
};

function makeQueryClient() {
  return new QueryClient({ defaultOptions: { queries: { retry: false } } });
}

function mockFetch(invoices) {
  global.fetch = jest.fn().mockResolvedValue({
    ok: true,
    json: () => Promise.resolve(invoices),
  });
}

function ContextSeeder({ cashier, children }) {
  const { setCashier } = useCareApp();
  useEffect(() => {
    if (cashier) setCashier(cashier);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

function renderSummary({ cashier = CASHIER, fetchInvoices = [INVOICE_A, INVOICE_B] } = {}) {
  mockFetch(fetchInvoices);
  return render(
    <QueryClientProvider client={makeQueryClient()}>
      <MemoryRouter initialEntries={["/register"]}>
        <CareAppProvider>
          <ContextSeeder cashier={cashier}>
            <Routes>
              <Route path="/register" element={<CashierSummary />} />
              <Route path="/invoices/:invoiceId" element={<div data-testid="invoice-panel" />} />
            </Routes>
          </ContextSeeder>
        </CareAppProvider>
      </MemoryRouter>
    </QueryClientProvider>,
  );
}

beforeEach(() => {
  mockSubscription.perform = jest.fn();
  jest.clearAllMocks();
});

describe("CashierSummary", () => {
  describe("income header", () => {
    it("renders the TODAY'S INCOME label", () => {
      renderSummary();
      expect(screen.getByText(/today's income/i)).toBeInTheDocument();
    });

    it("computes total from fetched invoiceList, not cashier.invoices_total", async () => {
      // INVOICE_A (60000) + INVOICE_B (65000) = 125000 cents = ₱1,250.00
      // CASHIER.invoices_total is 999999 cents (₱9,999.99) — must NOT appear
      renderSummary();
      expect(await screen.findByText(/1,250\.00/)).toBeInTheDocument();
      expect(screen.queryByText(/9,999\.99/)).not.toBeInTheDocument();
    });

    it("shows ₱0.00 while invoices are still loading", () => {
      // fetch never resolves during this synchronous check
      global.fetch = jest.fn(() => new Promise(() => {}));
      renderSummary();
      expect(screen.getByText(/0\.00/)).toBeInTheDocument();
    });
  });

  describe("invoice table", () => {
    it("renders a row per invoice with receipt number, customer name, and total", async () => {
      renderSummary({ fetchInvoices: [INVOICE_A, INVOICE_B] });
      expect(await screen.findByText("OR-2026-001")).toBeInTheDocument();
      expect(screen.getByText("Alice")).toBeInTheDocument();
      expect(screen.getByText(/600\.00/)).toBeInTheDocument();
      expect(screen.getByText("OR-2026-002")).toBeInTheDocument();
      expect(screen.getByText("Bob")).toBeInTheDocument();
      expect(screen.getByText(/650\.00/)).toBeInTheDocument();
    });

    it("renders 'No invoices yet' when the API returns an empty array", async () => {
      renderSummary({ fetchInvoices: [] });
      expect(await screen.findByText(/no invoices yet/i)).toBeInTheDocument();
    });

    it("renders '—' for invoices with no recipient", async () => {
      renderSummary({
        fetchInvoices: [
          { ...INVOICE_A, recipient: null, created_at: "2026-07-26T10:00:00Z" },
        ],
      });
      expect(await screen.findByText("—")).toBeInTheDocument();
    });
  });

  describe("data fetching", () => {
    it("fetches from /api/invoices with current_cashier param", async () => {
      renderSummary();
      await waitFor(() => expect(global.fetch).toHaveBeenCalled());
      const url = global.fetch.mock.calls[0][0];
      expect(url).toContain("current_cashier=1");
    });

    it("does not fetch when there is no cashier", () => {
      renderSummary({ cashier: null });
      expect(global.fetch).not.toHaveBeenCalled();
    });

    it("renders nothing when there is no cashier", () => {
      const { container } = renderSummary({ cashier: null });
      expect(container).toBeEmptyDOMElement();
    });
  });

  describe("Close your day button", () => {
    it("renders the Close your day button", () => {
      renderSummary();
      expect(
        screen.getByRole("button", { name: /close your day/i }),
      ).toBeInTheDocument();
    });

    it("opens CheckoutModal when Close your day is clicked", () => {
      renderSummary();
      fireEvent.click(screen.getByRole("button", { name: /close your day/i }));
      expect(screen.getByText(/closing register/i)).toBeInTheDocument();
    });

    it("closes CheckoutModal when Cancel is clicked without calling perform", () => {
      renderSummary();
      fireEvent.click(screen.getByRole("button", { name: /close your day/i }));
      fireEvent.click(screen.getByRole("button", { name: /cancel/i }));
      expect(screen.queryByText(/closing register/i)).not.toBeInTheDocument();
      expect(mockSubscription.perform).not.toHaveBeenCalled();
    });

    it("calls perform('checkout', { closing_cash_cents }) and closes modal on Check Out", () => {
      renderSummary();
      fireEvent.click(screen.getByRole("button", { name: /close your day/i }));
      fireEvent.change(screen.getByRole("spinbutton"), {
        target: { value: "500" },
      });
      fireEvent.click(screen.getByRole("button", { name: /check out/i }));
      expect(mockSubscription.perform).toHaveBeenCalledWith("checkout", {
        closing_cash_cents: 50000,
      });
      expect(screen.queryByText(/closing register/i)).not.toBeInTheDocument();
    });
  });
});
