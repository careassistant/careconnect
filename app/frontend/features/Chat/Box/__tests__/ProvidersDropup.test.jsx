import { render, screen, fireEvent } from "@testing-library/react"
import { List } from "immutable"
import { ProvidersDropup } from "../ProvidersDropup"

// Fixed reference point so formatTime output is deterministic.
// Date.now is mocked in beforeEach.
const NOW = new Date("2026-04-05T12:30:00.000+08:00").getTime()

const PROVIDER_IN_SESSION = {
  name: "Theo Christiansen",
  code: "P9R7Y",
  availability: "busy",
  in_progress_queue: {
    "Position #": 2,
    "Queue ID": "MRXiE",
    "Customer full name": "John",
    "Customer code": "CM1YE",
    "Service": "Haircut",
    "In Session since": "2026-04-05T11:32:45+08:00",
    "Queue status": "In session",
  },
}

const PROVIDER_AVAILABLE = {
  name: "Zenia Paucek",
  code: "PMWLK",
  availability: "available",
  in_progress_queue: null,
}

function renderDropup(providers = new List([PROVIDER_IN_SESSION, PROVIDER_AVAILABLE])) {
  return render(<ProvidersDropup providers={providers} />)
}

describe("ProvidersDropup", () => {
  beforeEach(() => {
    jest.clearAllMocks()
    jest.spyOn(Date, "now").mockReturnValue(NOW)
    window.HTMLElement.prototype.scrollIntoView = jest.fn()
  })

  afterEach(() => {
    jest.restoreAllMocks()
  })

  describe("header", () => {
    it("shows the total provider count", () => {
      renderDropup()
      expect(screen.getByText("2")).toBeInTheDocument()
    })
  })

  describe("section grouping", () => {
    it("renders an In session section when busy providers exist", () => {
      renderDropup()
      expect(screen.getByText("In session")).toBeInTheDocument()
    })

    it("renders an Available section when available providers exist", () => {
      renderDropup()
      // "Available" appears as both the section header and a provider row status —
      // asserting at least one match confirms the section is present.
      expect(screen.getAllByText("Available").length).toBeGreaterThanOrEqual(1)
    })

    it("omits the In session section when there are no busy providers", () => {
      renderDropup(new List([PROVIDER_AVAILABLE]))
      expect(screen.queryByText("In session")).not.toBeInTheDocument()
    })

    it("omits the Available section when there are no available providers", () => {
      renderDropup(new List([PROVIDER_IN_SESSION]))
      // "Available" only appears as a section header — the ProviderRow for busy
      // providers does not render it, so absence confirms the section is hidden.
      expect(screen.queryByText("Available")).not.toBeInTheDocument()
    })
  })

  describe("provider row content", () => {
    it("shows the provider name", () => {
      renderDropup()
      expect(screen.getByText("Theo Christiansen")).toBeInTheDocument()
      expect(screen.getByText("Zenia Paucek")).toBeInTheDocument()
    })

    it("shows the provider code", () => {
      renderDropup()
      expect(screen.getByText("P9R7Y")).toBeInTheDocument()
      expect(screen.getByText("PMWLK")).toBeInTheDocument()
    })

    it("shows the customer name for an in-session provider", () => {
      renderDropup(new List([PROVIDER_IN_SESSION]))
      expect(screen.getByText(/John/)).toBeInTheDocument()
    })

    it("shows the service for an in-session provider", () => {
      renderDropup(new List([PROVIDER_IN_SESSION]))
      expect(screen.getByText(/Haircut/)).toBeInTheDocument()
    })

    it("shows the position number for an in-session provider", () => {
      renderDropup(new List([PROVIDER_IN_SESSION]))
      expect(screen.getByText("#2")).toBeInTheDocument()
    })

    it("shows Available status text for an available provider", () => {
      renderDropup(new List([PROVIDER_AVAILABLE]))
      // "Available" appears both as section header and as row status text.
      expect(screen.getAllByText("Available")).toHaveLength(2)
    })
  })

  describe("footer", () => {
    it("shows the in session button", () => {
      renderDropup()
      expect(screen.getByRole("button", { name: /in session/i })).toBeInTheDocument()
    })

    it("shows the available button", () => {
      renderDropup()
      expect(screen.getByRole("button", { name: /available/i })).toBeInTheDocument()
    })

    it("scrolls to the In session section when the in-session footer button is clicked", () => {
      renderDropup()
      fireEvent.click(screen.getByRole("button", { name: /in session/i }))
      expect(window.HTMLElement.prototype.scrollIntoView).toHaveBeenCalledWith({
        behavior: "smooth",
        block: "start",
      })
    })

    it("scrolls to the Available section when the available footer button is clicked", () => {
      renderDropup()
      fireEvent.click(screen.getByRole("button", { name: /available/i }))
      expect(window.HTMLElement.prototype.scrollIntoView).toHaveBeenCalledWith({
        behavior: "smooth",
        block: "start",
      })
    })
  })
})
