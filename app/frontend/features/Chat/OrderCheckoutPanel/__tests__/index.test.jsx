import {
  render,
  screen,
  fireEvent,
  act,
  waitFor,
} from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useEffect } from "react";
import { List } from "immutable";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { OrderCheckoutPanel } from "../index";
import { CareAppProvider, useCareApp, updateCollection } from "../../CareAppContext";

jest.mock("react-router-dom", () => ({
  useParams: jest.fn(),
  useNavigate: jest.fn(),
}));

const { useParams, useNavigate } = require("react-router-dom");

function makeQueryClient() {
  return new QueryClient({ defaultOptions: { queries: { retry: false } } });
}

function makeItem(overrides = {}) {
  return {
    id: overrides.id ?? 1,
    description: overrides.description ?? "Haircut",
    amount: { cents: 50000, currency_iso: "PHP" },
    unit_qty: 1,
    direction: "debit",
    percentage_display: null,
    ...overrides,
  };
}

const ITEM_A = makeItem({ id: 1, description: "Haircut" });
const ITEM_B = makeItem({ id: 2, description: "Hair color" });

const ORDER_SINGLE_ITEM = {
  id: "1",
  receipt_number: "ORD-2026-0001",
  customer: { name: "John Smith" },
  line_items: [ITEM_A],
  total: { cents: 50000, currency_iso: "PHP" },
};

const ORDER_MULTI_ITEM = {
  id: "2",
  receipt_number: "ORD-2026-0002",
  customer: { name: "Jane Doe" },
  line_items: [ITEM_A, ITEM_B],
  total: { cents: 170000, currency_iso: "PHP" },
};

function mockFetchSuccess(orders) {
  global.fetch = jest.fn().mockResolvedValue({
    ok: true,
    json: () => Promise.resolve(orders),
  });
}

function mockFetchError() {
  global.fetch = jest.fn().mockResolvedValue({
    ok: false,
    status: 500,
  });
}

function renderPanel({
  orderIds = "1",
  fetchResponse = [ORDER_SINGLE_ITEM],
} = {}) {
  const mockNavigate = jest.fn();
  useParams.mockReturnValue({ orderIds });
  useNavigate.mockReturnValue(mockNavigate);
  mockFetchSuccess(fetchResponse);

  const result = render(
    <QueryClientProvider client={makeQueryClient()}>
      <CareAppProvider>
        <OrderCheckoutPanel />
      </CareAppProvider>
    </QueryClientProvider>,
  );
  return { ...result, mockNavigate };
}

// Renders the panel with a ref to the context's setOrders so tests can
// simulate channel updates (e.g. new line item broadcast from server).
function renderPanelWithContextRef({
  orderIds = "1",
  fetchResponse = [ORDER_SINGLE_ITEM],
} = {}) {
  const setOrdersRef = { current: null };

  function ContextCapture() {
    const { setOrders } = useCareApp();
    useEffect(() => { setOrdersRef.current = setOrders; }, [setOrders]);
    return null;
  }

  const mockNavigate = jest.fn();
  useParams.mockReturnValue({ orderIds });
  useNavigate.mockReturnValue(mockNavigate);
  mockFetchSuccess(fetchResponse);

  const result = render(
    <QueryClientProvider client={makeQueryClient()}>
      <CareAppProvider>
        <OrderCheckoutPanel />
        <ContextCapture />
      </CareAppProvider>
    </QueryClientProvider>,
  );
  return { ...result, mockNavigate, setOrdersRef };
}

describe("OrderCheckoutPanel", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  describe("loading state", () => {
    it("renders a loading message while the fetch is in flight", () => {
      renderPanel();
      expect(screen.getByText(/loading orders/i)).toBeInTheDocument();
    });

    it("renders the Checkout header during loading", () => {
      renderPanel();
      expect(screen.getByText(/checkout/i)).toBeInTheDocument();
    });

  });

  describe("error state", () => {
    it("renders an error message when the fetch fails", async () => {
      const mockNavigate = jest.fn();
      useParams.mockReturnValue({ orderIds: "1" });
      useNavigate.mockReturnValue(mockNavigate);
      mockFetchError();

      render(
        <QueryClientProvider client={makeQueryClient()}>
          <CareAppProvider>
            <OrderCheckoutPanel />
          </CareAppProvider>
        </QueryClientProvider>,
      );

      await screen.findByText(/failed to load orders/i);
    });
  });

  describe("rendering after successful fetch", () => {
    it("renders an OrderRow for each order in the fetch response", async () => {
      renderPanel({
        orderIds: "1,2",
        fetchResponse: [ORDER_SINGLE_ITEM, ORDER_MULTI_ITEM],
      });
      await screen.findByText("John Smith");
      expect(screen.getAllByText("John Smith").length).toBeGreaterThanOrEqual(
        1,
      );
      expect(screen.getAllByText("Jane Doe").length).toBeGreaterThanOrEqual(1);
    });

    it("renders the Checkout header", async () => {
      renderPanel();
      await screen.findByText("John Smith");
      expect(screen.getByText(/checkout/i)).toBeInTheDocument();
    });

    it("sends the orderIds as the ids query param", async () => {
      renderPanel({ orderIds: "O1AB2,O3CD4", fetchResponse: [] });
      await waitFor(() => expect(global.fetch).toHaveBeenCalled());
      const url = global.fetch.mock.calls[0][0];
      expect(url).toContain("ids=O1AB2%2CO3CD4");
    });

    it("calls setOrders with the fetched orders merged into context", async () => {
      let capturedOrders = null;
      const SpyConsumer = () => {
        const { orders } = useCareApp();
        capturedOrders = orders;
        return null;
      };
      render(
        <QueryClientProvider client={makeQueryClient()}>
          <CareAppProvider>
            <OrderCheckoutPanel />
            <SpyConsumer />
          </CareAppProvider>
        </QueryClientProvider>,
      );
      mockFetchSuccess([ORDER_SINGLE_ITEM]);
      useParams.mockReturnValue({ orderIds: "1" });
      useNavigate.mockReturnValue(jest.fn());

      await waitFor(() =>
        expect(capturedOrders?.find((o) => o.id === "1")).toBeTruthy(),
      );
    });
  });

  describe("hashid string order IDs", () => {
    it("renders the order when orderIds is a hashid string (not numeric)", async () => {
      const hashidOrder = {
        id: "O8XGN",
        receipt_number: "ORD-2026-0010",
        customer: { name: "Qen" },
        line_items: [makeItem({ id: 1, description: "Pomade" })],
        total: { cents: 55000, currency_iso: "PHP" },
      };
      renderPanel({ orderIds: "O8XGN", fetchResponse: [hashidOrder] });
      await screen.findByText("Qen");
      expect(screen.getByText("Pomade")).toBeInTheDocument();
    });

    it("does not permanently show the loading shell for hashid orderIds", async () => {
      const hashidOrder = {
        id: "O8XGN",
        receipt_number: "ORD-2026-0010",
        customer: { name: "Qen" },
        line_items: [makeItem({ id: 1, description: "Pomade" })],
        total: { cents: 55000, currency_iso: "PHP" },
      };
      renderPanel({ orderIds: "O8XGN", fetchResponse: [hashidOrder] });
      await screen.findByText("Qen");
      expect(screen.queryByText(/loading orders/i)).not.toBeInTheDocument();
    });
  });

  describe("context-driven rendering (channel updates)", () => {
    it("shows a new line item when it is added to context orders (simulates channel broadcast)", async () => {
      const { setOrdersRef } = renderPanelWithContextRef({
        orderIds: "1",
        fetchResponse: [ORDER_SINGLE_ITEM],
      });

      // Wait for initial render
      await screen.findByText("Haircut");

      const newItem = makeItem({ id: 99, description: "Head massage" });
      const updatedOrder = {
        ...ORDER_SINGLE_ITEM,
        line_items: [...ORDER_SINGLE_ITEM.line_items, newItem],
        total: { cents: 100000, currency_iso: "PHP" },
      };

      act(() => {
        setOrdersRef.current(updateCollection([updatedOrder]));
      });

      expect(await screen.findByText("Head massage")).toBeInTheDocument();
    });

    it("grand total updates when context orders change", async () => {
      const { setOrdersRef } = renderPanelWithContextRef({
        orderIds: "1",
        fetchResponse: [ORDER_SINGLE_ITEM],
      });

      await screen.findByText("Haircut");

      const newItem = makeItem({ id: 99, description: "Head massage", amount: { cents: 50000, currency_iso: "PHP" } });
      const updatedOrder = {
        ...ORDER_SINGLE_ITEM,
        line_items: [...ORDER_SINGLE_ITEM.line_items, newItem],
        total: { cents: 100000, currency_iso: "PHP" },
      };

      act(() => {
        setOrdersRef.current(updateCollection([updatedOrder]));
      });

      // Grand total should now reflect the updated total
      await waitFor(() => {
        expect(screen.getByText(/1,000\.00/)).toBeInTheDocument();
      });
    });
  });

  describe("removeItem mutation — panel reflects context update", () => {
    it("removes the item from the panel after a successful DELETE", async () => {
      const user = userEvent.setup();

      // First call: initial GET. Second call: DELETE line item.
      global.fetch = jest.fn()
        .mockResolvedValueOnce({
          ok: true,
          json: () => Promise.resolve([ORDER_MULTI_ITEM]),
        })
        .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve({}) });

      useParams.mockReturnValue({ orderIds: "2" });
      useNavigate.mockReturnValue(jest.fn());

      render(
        <QueryClientProvider client={makeQueryClient()}>
          <CareAppProvider>
            <OrderCheckoutPanel />
          </CareAppProvider>
        </QueryClientProvider>,
      );

      await screen.findByText("Hair color");

      // Select the "Hair color" row to reveal its remove button
      await user.click(screen.getByText("Hair color"));

      await act(async () => {
        fireEvent.click(screen.getByRole("button", { name: /remove hair color/i }));
      });

      await waitFor(() => {
        expect(screen.queryByText("Hair color")).not.toBeInTheDocument();
      });

      // "Haircut" should still be visible
      expect(screen.getByText("Haircut")).toBeInTheDocument();
    });
  });

  describe("removing a non-last item (no modal)", () => {
    it("does not show CancelOrderModal when a non-last item is removed", async () => {
      const user = userEvent.setup();
      renderPanel({ orderIds: "2", fetchResponse: [ORDER_MULTI_ITEM] });
      await screen.findByText("Haircut");
      await user.click(screen.getByText("Haircut"));
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }));
      expect(screen.queryByText(/cancel order\?/i)).not.toBeInTheDocument();
    });
  });

  describe("removing the last item (shows CancelOrderModal)", () => {
    it("shows CancelOrderModal when the only item's trash button is clicked", async () => {
      const user = userEvent.setup();
      renderPanel({ orderIds: "1", fetchResponse: [ORDER_SINGLE_ITEM] });
      await screen.findByText("Haircut");
      await user.click(screen.getByText("Haircut"));
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }));
      expect(screen.getByText(/cancel order\?/i)).toBeInTheDocument();
    });

    it("shows the correct receipt number in the modal", async () => {
      const user = userEvent.setup();
      renderPanel({ orderIds: "1", fetchResponse: [ORDER_SINGLE_ITEM] });
      await screen.findByText("Haircut");
      await user.click(screen.getByText("Haircut"));
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }));
      expect(screen.getByPlaceholderText("ORD-2026-0001")).toBeInTheDocument();
    });

    it("closes the modal without removing when Dismiss is clicked", async () => {
      const user = userEvent.setup();
      renderPanel({ orderIds: "1", fetchResponse: [ORDER_SINGLE_ITEM] });
      await screen.findByText("Haircut");
      await user.click(screen.getByText("Haircut"));
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }));
      expect(screen.getByText(/cancel order\?/i)).toBeInTheDocument();
      fireEvent.click(screen.getByRole("button", { name: /dismiss/i }));
      expect(screen.queryByText(/cancel order\?/i)).not.toBeInTheDocument();
      expect(screen.getByText("Haircut")).toBeInTheDocument();
    });

    it("closes the modal when Confirm is clicked with matching receipt number", async () => {
      const user = userEvent.setup();
      // Mock fetch to succeed for both the initial GET and the cancel DELETE
      global.fetch = jest.fn().mockResolvedValue({
        ok: true,
        json: () => Promise.resolve([ORDER_SINGLE_ITEM]),
      });
      renderPanel({ orderIds: "1", fetchResponse: [ORDER_SINGLE_ITEM] });
      await screen.findByText("Haircut");

      await user.click(screen.getByText("Haircut"));
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }));
      expect(screen.getByText(/cancel order\?/i)).toBeInTheDocument();

      const input = screen.getByPlaceholderText("ORD-2026-0001");
      fireEvent.change(input, { target: { value: "ORD-2026-0001" } });

      await act(async () => {
        fireEvent.click(screen.getByRole("button", { name: /cancel order/i }));
      });

      await waitFor(() => {
        expect(screen.queryByText(/cancel order\?/i)).not.toBeInTheDocument();
      });
    });
  });
});
