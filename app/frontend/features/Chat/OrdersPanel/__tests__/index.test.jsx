import { render, screen, fireEvent } from "@testing-library/react";
import { useEffect } from "react";
import { List } from "immutable";
import { MemoryRouter, Routes, Route, useLocation } from "react-router-dom";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { OrdersPanel } from "../index";

function ContextSeeder({ orders, children }) {
  const { setOrders } = useCareApp();
  useEffect(() => {
    if (orders) setOrders(orders);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

function LocationProbe() {
  const loc = useLocation();
  return <div data-testid="loc">{loc.pathname}</div>;
}

function renderPanel(orders) {
  return render(
    <MemoryRouter initialEntries={["/register"]}>
      <CareAppProvider>
        <ContextSeeder orders={orders}>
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
          </Routes>
        </ContextSeeder>
      </CareAppProvider>
    </MemoryRouter>,
  );
}

const ORDER = {
  id: 7,
  receipt_number: "ORD-2026-0777",
  status: "checking_out",
  total: { cents: 1000, currency_iso: "PHP" },
  customer: { name: "Lila", customer_code: "CLILA" },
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
});
