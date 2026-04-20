import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MemoryRouter, Routes, Route } from "react-router-dom";
import { List } from "immutable";
import { useEffect } from "react";
import { OrderPaymentPanel } from "../index";
import { CareAppProvider, useCareApp } from "../../CareAppContext";

function ContextSpy({ stateRef }) {
  const ctx = useCareApp();
  stateRef.current = ctx;
  return null;
}

function OrderSeeder({ orders }) {
  const { setOrders } = useCareApp();
  useEffect(() => {
    if (orders.length > 0) setOrders(new List(orders));
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return null;
}

function renderPanel({
  orderIds = "101",
  searchParams = {},
  initialOrders = [],
} = {}) {
  const queryClient = new QueryClient({
    defaultOptions: {
      queries: { retry: false },
      mutations: { retry: false },
    },
  });
  const params = new URLSearchParams({
    total: "10000",
    currency: "PHP",
    ...searchParams,
  });
  const stateRef = { current: null };

  const utils = render(
    <CareAppProvider>
      <ContextSpy stateRef={stateRef} />
      <OrderSeeder orders={initialOrders} />
      <QueryClientProvider client={queryClient}>
        <MemoryRouter initialEntries={[`/payment/${orderIds}?${params}`]}>
          <Routes>
            <Route path="/payment/:orderIds" element={<OrderPaymentPanel />} />
            <Route path="/invoice/:id" element={<div>Invoice page</div>} />
            <Route
              path="/checkout/:orderIds"
              element={<div>Checkout page</div>}
            />
          </Routes>
        </MemoryRouter>
      </QueryClientProvider>
    </CareAppProvider>,
  );

  return { ...utils, stateRef };
}

describe("OrderPaymentPanel", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    global.fetch = jest.fn().mockResolvedValue({
      ok: true,
      json: async () => ({ id: "inv-1" }),
    });
    document.head.innerHTML = '<meta name="csrf-token" content="test-token" />';
  });

  afterEach(() => {
    delete global.fetch;
  });

  it("shows the amount due from the URL total param", () => {
    renderPanel({ searchParams: { total: "10000", currency: "PHP" } });
    expect(screen.getByText(/100\.00/)).toBeInTheDocument();
  });

  it("renders the cash tendered input", () => {
    renderPanel();
    expect(screen.getByPlaceholderText("0.00")).toBeInTheDocument();
  });

  it("navigates back to checkout when the back button is clicked", async () => {
    const user = userEvent.setup();
    renderPanel({ orderIds: "101" });

    await user.click(screen.getByText(/← Checkout/));

    expect(screen.getByText("Checkout page")).toBeInTheDocument();
  });

  describe("successful payment", () => {
    it("navigates to the invoice page", async () => {
      const user = userEvent.setup();
      renderPanel({ orderIds: "101" });

      await user.type(screen.getByPlaceholderText("0.00"), "200");
      await user.click(
        screen.getByRole("button", { name: /confirm payment/i }),
      );

      await waitFor(() => {
        expect(screen.getByText("Invoice page")).toBeInTheDocument();
      });
    });

    it("removes the paid order from context", async () => {
      const user = userEvent.setup();
      const { stateRef } = renderPanel({
        orderIds: "101",
        initialOrders: [
          { id: "101", status: "checking_out" },
          { id: "202", status: "draft" },
        ],
      });

      await waitFor(() => expect(stateRef.current.orders.size).toBe(2));

      await user.type(screen.getByPlaceholderText("0.00"), "200");
      await user.click(
        screen.getByRole("button", { name: /confirm payment/i }),
      );

      await waitFor(() => {
        const ids = stateRef.current.orders.map((o) => o.id).toJS();
        expect(ids).not.toContain("101");
      });
    });

    it("posts order IDs and payment method to /api/invoices", async () => {
      const user = userEvent.setup();
      renderPanel({ orderIds: "101,202" });

      await user.type(screen.getByPlaceholderText("0.00"), "200");
      await user.click(
        screen.getByRole("button", { name: /confirm payment/i }),
      );

      await waitFor(() => {
        expect(global.fetch).toHaveBeenCalledWith(
          "/api/invoices",
          expect.objectContaining({
            method: "POST",
            body: expect.stringContaining('"order_ids":["101","202"]'),
          }),
        );
      });
    });

    it("includes autoRecipient in the payload when provided", async () => {
      const user = userEvent.setup();
      renderPanel({
        orderIds: "101",
        searchParams: { total: "10000", currency: "PHP", recipient: "Alice" },
      });

      await user.type(screen.getByPlaceholderText("0.00"), "200");
      await user.click(
        screen.getByRole("button", { name: /confirm payment/i }),
      );

      await waitFor(() => {
        const body = JSON.parse(global.fetch.mock.calls[0][1].body);
        expect(body.recipient_name).toBe("Alice");
      });
    });
  });

  describe("failed payment", () => {
    it("shows the error message returned by the server", async () => {
      global.fetch.mockResolvedValueOnce({
        ok: false,
        json: async () => ({ error: "Payment declined" }),
      });

      const user = userEvent.setup();
      renderPanel();

      await user.type(screen.getByPlaceholderText("0.00"), "200");
      await user.click(
        screen.getByRole("button", { name: /confirm payment/i }),
      );

      expect(await screen.findByText("Payment declined")).toBeInTheDocument();
    });
  });

  describe("multi-order payment", () => {
    it("shows the recipient name input", () => {
      renderPanel({
        searchParams: { total: "10000", currency: "PHP", multi: "1" },
      });
      expect(screen.getByPlaceholderText("Recipient name")).toBeInTheDocument();
    });

    it("disables confirm until a recipient name is provided", async () => {
      const user = userEvent.setup();
      renderPanel({
        searchParams: { total: "10000", currency: "PHP", multi: "1" },
      });

      await user.type(screen.getByPlaceholderText("0.00"), "200");

      expect(
        screen.getByRole("button", { name: /confirm payment/i }),
      ).toBeDisabled();
    });

    it("includes the recipient name in the payload", async () => {
      const user = userEvent.setup();
      renderPanel({
        searchParams: { total: "10000", currency: "PHP", multi: "1" },
      });

      await user.type(screen.getByPlaceholderText("0.00"), "200");
      await user.type(screen.getByPlaceholderText("Recipient name"), "Bob");
      await user.click(
        screen.getByRole("button", { name: /confirm payment/i }),
      );

      await waitFor(() => {
        const body = JSON.parse(global.fetch.mock.calls[0][1].body);
        expect(body.recipient_name).toBe("Bob");
      });
    });
  });
});
