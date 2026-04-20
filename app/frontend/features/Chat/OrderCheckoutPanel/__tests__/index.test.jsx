import {
  render,
  screen,
  fireEvent,
  act,
  waitFor,
} from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { List } from "immutable";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { OrderCheckoutPanel } from "../index";
import { CareAppProvider, useCareApp } from "../../CareAppContext";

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

    it("renders a functional close button during loading", async () => {
      const { mockNavigate } = renderPanel();
      fireEvent.click(screen.getByRole("button", { name: /close checkout/i }));
      expect(mockNavigate).toHaveBeenCalledWith("/");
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

    it("navigates to / when close button is clicked", async () => {
      const { mockNavigate } = renderPanel();
      await screen.findByText("John Smith");
      const user = userEvent.setup();
      await user.click(screen.getByRole("button", { name: /close checkout/i }));
      expect(mockNavigate).toHaveBeenCalledWith("/");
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
