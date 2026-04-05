import { render, screen, fireEvent } from "@testing-library/react"
import { List } from "immutable"
import { QueuedCustomersDropup } from "../QueuedCustomersDropup"

// Fixed reference point for all waiting-time calculations in this file.
// Date.now is mocked to return this value in beforeEach.
const NOW = new Date("2026-04-05T12:30:00.000+08:00").getTime()
const ago = (minutes) => new Date(NOW - minutes * 60 * 1000).toISOString()

const BOOKING_IN_SESSION = {
  "Queue ID": "Q-2",
  "Queue status": "In session",
  "Customer full name": "Ben",
  "Customer code": "CXXJ2",
  "Pro full name": "Perry Connelly",
  "Waiting since": "",
  "In Session since": ago(10),
  "Service": "Hair coloring",
  "Position #": 1,
}

// Upcoming — 5 min wait (normal, no badge)
const BOOKING_UPCOMING_NORMAL = {
  "Queue ID": "Q-1",
  "Queue status": "Upcoming",
  "Customer full name": "Ana",
  "Customer code": "CM1YE",
  "Pro full name": "",
  "Waiting since": ago(5),
  "In Session since": "",
  "Service": "Haircut",
  "Position #": 2,
}

// Upcoming — 20 min wait (warning badge)
const BOOKING_UPCOMING_WARNING = {
  "Queue ID": "Q-3",
  "Queue status": "Upcoming",
  "Customer full name": "Carl",
  "Customer code": "CM3AB",
  "Pro full name": "",
  "Waiting since": ago(20),
  "In Session since": "",
  "Service": "Massage",
  "Position #": 3,
}

// Upcoming — 35 min wait (urgent badge)
const BOOKING_UPCOMING_URGENT = {
  "Queue ID": "Q-4",
  "Queue status": "Upcoming",
  "Customer full name": "Diana",
  "Customer code": "CM4CD",
  "Pro full name": "",
  "Waiting since": ago(35),
  "In Session since": "",
  "Service": "Facial",
  "Position #": 4,
}

function renderDropup(bookings = new List([BOOKING_IN_SESSION, BOOKING_UPCOMING_NORMAL])) {
  return render(<QueuedCustomersDropup bookings={bookings} />)
}

describe("QueuedCustomersDropup", () => {
  beforeEach(() => {
    jest.clearAllMocks()
    jest.spyOn(Date, "now").mockReturnValue(NOW)
    window.HTMLElement.prototype.scrollIntoView = jest.fn()
  })

  afterEach(() => {
    jest.restoreAllMocks()
  })

  describe("header", () => {
    it("shows the total booking count", () => {
      renderDropup()
      expect(screen.getByText("2")).toBeInTheDocument()
    })
  })

  describe("section grouping", () => {
    it("renders an In session section when there are in-session bookings", () => {
      renderDropup()
      expect(screen.getByText("In session")).toBeInTheDocument()
    })

    it("renders an Upcoming section when there are upcoming bookings", () => {
      renderDropup()
      expect(screen.getByText("Upcoming")).toBeInTheDocument()
    })

    it("omits the In session section when there are no in-session bookings", () => {
      renderDropup(new List([BOOKING_UPCOMING_NORMAL]))
      expect(screen.queryByText("In session")).not.toBeInTheDocument()
    })

    it("omits the Upcoming section when there are no upcoming bookings", () => {
      renderDropup(new List([BOOKING_IN_SESSION]))
      expect(screen.queryByText("Upcoming")).not.toBeInTheDocument()
    })
  })

  describe("booking row content", () => {
    it("shows the customer full name", () => {
      renderDropup()
      expect(screen.getByText("Ben")).toBeInTheDocument()
      expect(screen.getByText("Ana")).toBeInTheDocument()
    })

    it("shows the customer code", () => {
      renderDropup()
      expect(screen.getByText("CXXJ2")).toBeInTheDocument()
    })

    it("shows the service name", () => {
      renderDropup()
      expect(screen.getByText("Hair coloring")).toBeInTheDocument()
      expect(screen.getByText("Haircut")).toBeInTheDocument()
    })

    it("shows the pro full name when present", () => {
      renderDropup()
      expect(screen.getByText("Perry Connelly")).toBeInTheDocument()
    })

    it("does not render a pro name when the field is empty", () => {
      renderDropup(new List([BOOKING_UPCOMING_NORMAL]))
      expect(screen.queryByText("Perry Connelly")).not.toBeInTheDocument()
    })

    it("shows the position number", () => {
      renderDropup(new List([BOOKING_IN_SESSION]))
      expect(screen.getByText("#1")).toBeInTheDocument()
    })
  })

  describe("waiting time warning", () => {
    it("shows no warning badge when wait is under 15 minutes", () => {
      renderDropup(new List([BOOKING_UPCOMING_NORMAL]))
      expect(screen.queryByText(/^\d+m$/)).not.toBeInTheDocument()
    })

    it("shows a warning badge when waiting 15–29 minutes", () => {
      renderDropup(new List([BOOKING_UPCOMING_WARNING]))
      expect(screen.getByText("20m")).toBeInTheDocument()
    })

    it("shows an urgent badge when waiting 30 or more minutes", () => {
      renderDropup(new List([BOOKING_UPCOMING_URGENT]))
      expect(screen.getByText("35m")).toBeInTheDocument()
    })

    it("never shows a waiting badge on in-session rows", () => {
      renderDropup(new List([BOOKING_IN_SESSION]))
      expect(screen.queryByText(/^\d+m$/)).not.toBeInTheDocument()
    })
  })

  describe("footer", () => {
    it("shows the in-session count as a clickable button", () => {
      renderDropup()
      expect(screen.getByRole("button", { name: /in session/i })).toBeInTheDocument()
    })

    it("shows the upcoming count as a clickable button", () => {
      renderDropup()
      expect(screen.getByRole("button", { name: /upcoming/i })).toBeInTheDocument()
    })

    it("scrolls to the In session section when the in-session footer button is clicked", () => {
      renderDropup()
      fireEvent.click(screen.getByRole("button", { name: /in session/i }))
      expect(window.HTMLElement.prototype.scrollIntoView).toHaveBeenCalledWith({
        behavior: "smooth",
        block: "start",
      })
    })

    it("scrolls to the Upcoming section when the upcoming footer button is clicked", () => {
      renderDropup()
      fireEvent.click(screen.getByRole("button", { name: /upcoming/i }))
      expect(window.HTMLElement.prototype.scrollIntoView).toHaveBeenCalledWith({
        behavior: "smooth",
        block: "start",
      })
    })
  })
})
