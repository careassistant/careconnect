import { render, screen, fireEvent, act } from "@testing-library/react";
import { useEffect } from "react";
import { List } from "immutable";
import { MemoryRouter, Routes, Route } from "react-router-dom";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { CashierSummary } from "../CashierSummary";
import { mockSubscription } from "@rails/actioncable";

const CASHIER = {
  name: "Terminal A",
  invoices_total: { cents: 125000, currency_iso: "PHP" },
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

function ContextSeeder({ cashier, invoices, children }) {
  const { setCashier, setInvoices } = useCareApp();
  useEffect(() => {
    if (cashier) setCashier(cashier);
    if (invoices) setInvoices(invoices);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

function renderSummary({ cashier = CASHIER, invoices } = {}) {
  return render(
    <MemoryRouter initialEntries={["/register"]}>
      <CareAppProvider>
        <ContextSeeder cashier={cashier} invoices={invoices}>
          <Routes>
            <Route path="/register" element={<CashierSummary />} />
            <Route path="/invoices/:invoiceId" element={<div data-testid="invoice-panel" />} />
          </Routes>
        </ContextSeeder>
      </CareAppProvider>
    </MemoryRouter>,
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

    it("renders cashier.invoices_total formatted as money", () => {
      renderSummary();
      // 125000 cents = ₱1,250.00
      expect(screen.getByText(/1,250\.00/)).toBeInTheDocument();
    });
  });

  describe("invoice table", () => {
    it("renders a row per invoice with receipt number, customer name, and total", () => {
      renderSummary({ invoices: new List([INVOICE_A, INVOICE_B]) });
      expect(screen.getByText("OR-2026-001")).toBeInTheDocument();
      expect(screen.getByText("Alice")).toBeInTheDocument();
      expect(screen.getByText(/600\.00/)).toBeInTheDocument();
      expect(screen.getByText("OR-2026-002")).toBeInTheDocument();
      expect(screen.getByText("Bob")).toBeInTheDocument();
      expect(screen.getByText(/650\.00/)).toBeInTheDocument();
    });

    it("renders 'No invoices yet' when invoices list is empty", () => {
      renderSummary({ invoices: new List([]) });
      expect(screen.getByText(/no invoices yet/i)).toBeInTheDocument();
    });

    it("renders 'No invoices yet' when no invoices have been seeded", () => {
      renderSummary();
      expect(screen.getByText(/no invoices yet/i)).toBeInTheDocument();
    });

    it("renders '—' for invoices with no recipient", () => {
      renderSummary({
        invoices: new List([{ ...INVOICE_A, recipient: null }]),
      });
      expect(screen.getByText("—")).toBeInTheDocument();
    });

    it("navigates to /invoices/:id when a row is clicked", () => {
      renderSummary({ invoices: new List([INVOICE_A]) });
      act(() => {
        fireEvent.click(screen.getAllByRole("link", { name: "OR-2026-001" })[0]);
      });
      expect(screen.getByTestId("invoice-panel")).toBeInTheDocument();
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
