import { render, screen, fireEvent, act } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { List } from "immutable"
import { useEffect } from "react"
import { OrderCheckoutPanel } from "../index"
import { CareAppProvider, useCareApp } from "../../CareAppContext"

// react-router-dom is mocked at module level so we can control useParams and
// useNavigate per test without needing a full Router setup.
jest.mock("react-router-dom", () => ({
  useParams: jest.fn(),
  useNavigate: jest.fn(),
}))

const { useParams, useNavigate } = require("react-router-dom")

// Immutable List wrapper that also exposes toArray().
function makeOrdersList(orders) {
  return new List(orders)
}

// A line_item shape used in tests.
function makeItem(overrides = {}) {
  return {
    id: overrides.id ?? 1,
    description: overrides.description ?? "Haircut",
    unit_price: { cents: 50000, currency_iso: "PHP" },
    unit_qty: 1,
    direction: "debit",
    percentage_display: null,
    ...overrides,
  }
}

const ITEM_A = makeItem({ id: 1, description: "Haircut" })
const ITEM_B = makeItem({ id: 2, description: "Hair color" })

const ORDER_SINGLE_ITEM = {
  id: "1",
  receipt_number: "ORD-2026-0001",
  customer: { name: "John Smith" },
  line_items: [ITEM_A],
  total: { cents: 50000, currency_iso: "PHP" },
}

const ORDER_MULTI_ITEM = {
  id: "2",
  receipt_number: "ORD-2026-0002",
  customer: { name: "Jane Doe" },
  line_items: [ITEM_A, ITEM_B],
  total: { cents: 170000, currency_iso: "PHP" },
}

// Seeder — inject orders into context state before the component renders.
function ContextSeeder({ orders, children }) {
  const { setOrders } = useCareApp()
  useEffect(() => {
    if (orders) setOrders(orders)
  }, []) // eslint-disable-line react-hooks/exhaustive-deps
  return children
}

function renderPanel({ orderIds = "1", orders = makeOrdersList([ORDER_SINGLE_ITEM]) } = {}) {
  const mockNavigate = jest.fn()
  useParams.mockReturnValue({ orderIds })
  useNavigate.mockReturnValue(mockNavigate)

  const result = render(
    <CareAppProvider>
      <ContextSeeder orders={orders}>
        <OrderCheckoutPanel />
      </ContextSeeder>
    </CareAppProvider>,
  )
  return { ...result, mockNavigate }
}

describe("OrderCheckoutPanel", () => {
  beforeEach(() => {
    jest.clearAllMocks()
  })

  describe("rendering", () => {
    it("renders an OrderRow for each order matching the orderIds param", () => {
      renderPanel({
        orderIds: "1,2",
        orders: makeOrdersList([ORDER_SINGLE_ITEM, ORDER_MULTI_ITEM]),
      })
      // Both customer names should appear in their OrderRow headers.
      expect(screen.getAllByText("John Smith").length).toBeGreaterThanOrEqual(1)
      expect(screen.getAllByText("Jane Doe").length).toBeGreaterThanOrEqual(1)
    })

    it("does not render orders whose id is not in orderIds", () => {
      renderPanel({
        orderIds: "1",
        orders: makeOrdersList([ORDER_SINGLE_ITEM, ORDER_MULTI_ITEM]),
      })
      // "John Smith" appears in both the OrderRow header and the Bill to section
      // for a single-order checkout; assert it appears but Jane Doe (order 2) does not.
      expect(screen.getAllByText("John Smith").length).toBeGreaterThanOrEqual(1)
      expect(screen.queryByText("Jane Doe")).not.toBeInTheDocument()
    })

    it("renders the Checkout header", () => {
      renderPanel()
      expect(screen.getByText(/checkout/i)).toBeInTheDocument()
    })

    it("renders a close button", () => {
      renderPanel()
      expect(screen.getByRole("button", { name: /close checkout/i })).toBeInTheDocument()
    })

    it("navigates to / when close button is clicked", async () => {
      const { mockNavigate } = renderPanel()
      const user = userEvent.setup()
      await user.click(screen.getByRole("button", { name: /close checkout/i }))
      expect(mockNavigate).toHaveBeenCalledWith("/")
    })
  })

  describe("removing a non-last item (void — no modal)", () => {
    it("does not show CancelOrderModal when a non-last item is removed", async () => {
      const user = userEvent.setup()
      renderPanel({
        orderIds: "2",
        orders: makeOrdersList([ORDER_MULTI_ITEM]),
      })
      // Select the row first, then click the trash button.
      await user.click(screen.getByText("Haircut"))
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }))
      expect(screen.queryByText(/cancel order\?/i)).not.toBeInTheDocument()
    })
  })

  describe("removing the last item (shows CancelOrderModal)", () => {
    it("shows CancelOrderModal when the only item's trash button is clicked", async () => {
      const user = userEvent.setup()
      renderPanel({
        orderIds: "1",
        orders: makeOrdersList([ORDER_SINGLE_ITEM]),
      })
      await user.click(screen.getByText("Haircut"))
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }))
      expect(screen.getByText(/cancel order\?/i)).toBeInTheDocument()
    })

    it("shows the correct order receipt number in the modal copy", async () => {
      const user = userEvent.setup()
      renderPanel({
        orderIds: "1",
        orders: makeOrdersList([ORDER_SINGLE_ITEM]),
      })
      await user.click(screen.getByText("Haircut"))
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }))
      // The modal heading is visible and shows the receipt number as placeholder.
      expect(screen.getByText(/cancel order\?/i)).toBeInTheDocument()
      expect(screen.getByPlaceholderText("ORD-2026-0001")).toBeInTheDocument()
    })

    it("closes the modal without removing the item when Dismiss is clicked", async () => {
      const user = userEvent.setup()
      renderPanel({
        orderIds: "1",
        orders: makeOrdersList([ORDER_SINGLE_ITEM]),
      })
      await user.click(screen.getByText("Haircut"))
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }))
      expect(screen.getByText(/cancel order\?/i)).toBeInTheDocument()

      fireEvent.click(screen.getByRole("button", { name: /dismiss/i }))
      expect(screen.queryByText(/cancel order\?/i)).not.toBeInTheDocument()
      // The item row is still there.
      expect(screen.getByText("Haircut")).toBeInTheDocument()
    })

    it("closes the modal when Confirm is clicked with matching input", async () => {
      jest.useFakeTimers()
      const user = userEvent.setup({ advanceTimers: jest.advanceTimersByTime })
      renderPanel({
        orderIds: "1",
        orders: makeOrdersList([ORDER_SINGLE_ITEM]),
      })
      await user.click(screen.getByText("Haircut"))
      fireEvent.click(screen.getByRole("button", { name: /remove haircut/i }))
      expect(screen.getByText(/cancel order\?/i)).toBeInTheDocument()

      act(() => { jest.advanceTimersByTime(50) })

      const input = screen.getByPlaceholderText("ORD-2026-0001")
      fireEvent.change(input, { target: { value: "ORD-2026-0001" } })
      fireEvent.click(screen.getByRole("button", { name: /cancel order/i }))

      expect(screen.queryByText(/cancel order\?/i)).not.toBeInTheDocument()
      jest.useRealTimers()
    })
  })
})
