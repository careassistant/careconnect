import { render, screen, act } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { CancelOrderModal } from "../CancelOrderModal"

const ORDER = { receipt_number: "ORD-2026-0001" }

function renderModal(props = {}) {
  const defaults = {
    order: ORDER,
    onConfirm: jest.fn(),
    onDismiss: jest.fn(),
  }
  return render(<CancelOrderModal {...defaults} {...props} />)
}

describe("CancelOrderModal", () => {
  beforeEach(() => {
    jest.clearAllMocks()
    jest.useFakeTimers()
  })

  afterEach(() => {
    jest.useRealTimers()
  })

  describe("rendering", () => {
    it("shows the cancel order heading", () => {
      renderModal()
      expect(screen.getByText("Cancel order?")).toBeInTheDocument()
    })

    it("shows the receipt number in the warning copy", () => {
      renderModal()
      expect(screen.getByText(ORDER.receipt_number)).toBeInTheDocument()
    })

    it("shows the input with the receipt number as placeholder", () => {
      renderModal()
      expect(screen.getByPlaceholderText(ORDER.receipt_number)).toBeInTheDocument()
    })

    it("renders the Dismiss button", () => {
      renderModal()
      expect(screen.getByRole("button", { name: /dismiss/i })).toBeInTheDocument()
    })

    it("renders the Cancel order button", () => {
      renderModal()
      expect(screen.getByRole("button", { name: /cancel order/i })).toBeInTheDocument()
    })
  })

  describe("Cancel order button disabled state", () => {
    it("is disabled when the input is empty", () => {
      renderModal()
      expect(screen.getByRole("button", { name: /cancel order/i })).toBeDisabled()
    })

    it("is disabled when the input does not match the receipt number", async () => {
      const user = userEvent.setup({ advanceTimers: jest.advanceTimersByTime })
      renderModal()
      await user.type(screen.getByPlaceholderText(ORDER.receipt_number), "ORD-2026-0002")
      expect(screen.getByRole("button", { name: /cancel order/i })).toBeDisabled()
    })

    it("is disabled when the input is only a partial match", async () => {
      const user = userEvent.setup({ advanceTimers: jest.advanceTimersByTime })
      renderModal()
      await user.type(screen.getByPlaceholderText(ORDER.receipt_number), "ORD-2026")
      expect(screen.getByRole("button", { name: /cancel order/i })).toBeDisabled()
    })

    it("is enabled once the input exactly matches the receipt number", async () => {
      const user = userEvent.setup({ advanceTimers: jest.advanceTimersByTime })
      renderModal()
      await user.type(screen.getByPlaceholderText(ORDER.receipt_number), ORDER.receipt_number)
      expect(screen.getByRole("button", { name: /cancel order/i })).not.toBeDisabled()
    })
  })

  describe("interactions", () => {
    it("calls onConfirm when Cancel order is clicked with matching input", async () => {
      const onConfirm = jest.fn()
      const user = userEvent.setup({ advanceTimers: jest.advanceTimersByTime })
      renderModal({ onConfirm })
      await user.type(screen.getByPlaceholderText(ORDER.receipt_number), ORDER.receipt_number)
      await user.click(screen.getByRole("button", { name: /cancel order/i }))
      expect(onConfirm).toHaveBeenCalledTimes(1)
    })

    it("does not call onConfirm when Cancel order is clicked with non-matching input", async () => {
      const onConfirm = jest.fn()
      const user = userEvent.setup({ advanceTimers: jest.advanceTimersByTime })
      renderModal({ onConfirm })
      await user.type(screen.getByPlaceholderText(ORDER.receipt_number), "wrong")
      await user.click(screen.getByRole("button", { name: /cancel order/i }))
      expect(onConfirm).not.toHaveBeenCalled()
    })

    it("calls onDismiss when Dismiss is clicked", async () => {
      const onDismiss = jest.fn()
      const user = userEvent.setup({ advanceTimers: jest.advanceTimersByTime })
      renderModal({ onDismiss })
      await user.click(screen.getByRole("button", { name: /dismiss/i }))
      expect(onDismiss).toHaveBeenCalledTimes(1)
    })
  })

  describe("auto-focus", () => {
    it("focuses the input after the 50ms delay", () => {
      renderModal()
      const input = screen.getByPlaceholderText(ORDER.receipt_number)
      act(() => {
        jest.advanceTimersByTime(50)
      })
      expect(document.activeElement).toBe(input)
    })

    it("does not focus the input before the delay elapses", () => {
      renderModal()
      const input = screen.getByPlaceholderText(ORDER.receipt_number)
      act(() => {
        jest.advanceTimersByTime(10)
      })
      expect(document.activeElement).not.toBe(input)
    })
  })
})
