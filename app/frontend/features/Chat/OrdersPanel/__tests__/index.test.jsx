import { render, screen, fireEvent } from "@testing-library/react";
import { useEffect } from "react";
import { List } from "immutable";
import { MemoryRouter, Routes, Route, useLocation } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { OrdersPanel } from "../index";

function makeQueryClient() {
  return new QueryClient({ defaultOptions: { queries: { retry: false } } });
}

function ContextSeeder({ orders, cashier, children }) {
  const { setOrders, setCashier } = useCareApp();
  useEffect(() => {
    if (orders) setOrders(orders);
    if (cashier) setCashier(cashier);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

function LocationProbe() {
  const loc = useLocation();
  return <div data-testid="loc">{loc.pathname}</div>;
}

function renderPanel(orders, { cashier } = {}) {
  global.fetch = jest.fn().mockResolvedValue({ ok: true, json: () => Promise.resolve([]) });
  return render(
    <QueryClientProvider client={makeQueryClient()}>
      <MemoryRouter initialEntries={["/register"]}>
        <CareAppProvider>
          <ContextSeeder orders={orders} cashier={cashier}>
            <Routes>
              <Route
                path="/register"
                element={
                  <>
                    <OrdersPanel />
                    <LocationProbe />
                  </>
                }
              />
              <Route path="/checkout/:orderIds" element={<LocationProbe />} />
              <Route path="/invoices/:invoiceId" element={<LocationProbe />} />
            </Routes>
          </ContextSeeder>
        </CareAppProvider>
      </MemoryRouter>
    </QueryClientProvider>,
  );
}

const ORDER = {
  id: 7,
  receipt_number: "ORD-2026-0777",
  status: "checking_out",
  total: { cents: 1000, currency_iso: "PHP" },
  customer: { name: "Lila", customer_code: "CLILA" },
};

const CASHIER = {
  name: "Terminal A",
  invoices_total: { cents: 150000, currency_iso: "PHP" },
  opening_cash: { cents: 50000, currency_iso: "PHP" },
};

describe("OrdersPanel", () => {
  it("shows 'Register' title", () => {
    renderPanel(new List([ORDER]));
    expect(screen.getByText("Register")).toBeInTheDocument();
  });

  it("filters orders to checking_out", () => {
    const orders = new List([
      ORDER,
      { ...ORDER, id: 8, status: "draft", customer: { name: "Max" } },
    ]);
    renderPanel(orders);
    expect(screen.getByText("Lila")).toBeInTheDocument();
    expect(screen.queryByText("Max")).not.toBeInTheDocument();
  });

  it("shows empty state when no checking_out orders", () => {
    renderPanel(new List([]));
    expect(screen.getByText(/no orders to check out/i)).toBeInTheDocument();
  });

  it("navigates to /checkout/:ids when Checkout is clicked", () => {
    renderPanel(new List([ORDER]));
    fireEvent.click(screen.getByText("Lila").closest("button"));
    fireEvent.click(screen.getByRole("button", { name: "Checkout" }));
    expect(screen.getByTestId("loc")).toHaveTextContent("/checkout/7");
  });

  it("renders CashierSummary income header when cashier is set and no checking_out orders", () => {
    renderPanel(new List([]), { cashier: CASHIER });
    expect(screen.getByText(/today's income/i)).toBeInTheDocument();
  });

  it("renders OrderList (not CashierSummary) when cashier is set and checking_out orders exist", () => {
    renderPanel(new List([ORDER]), { cashier: CASHIER });
    expect(screen.queryByText(/today's income/i)).not.toBeInTheDocument();
    expect(screen.getByText("Lila")).toBeInTheDocument();
  });
});
