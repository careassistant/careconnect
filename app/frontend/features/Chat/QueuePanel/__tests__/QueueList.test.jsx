import { render, screen } from "@testing-library/react";
import { List } from "immutable";
import { QueueList } from "../QueueList";

const NOW = new Date("2026-04-05T12:30:00.000+08:00").getTime();
const ago = (minutes) => new Date(NOW - minutes * 60 * 1000).toISOString();

const BOOKING_IN_SESSION = {
  queue_id: "Q-2",
  queue_status: "In session",
  customer_full_name: "Ben",
  customer_code: "CXXJ2",
  pro_full_name: "Perry Connelly",
  waiting_since: "",
  in_session_since: ago(10),
  service: "Hair coloring",
  position: 1,
};

const BOOKING_UPCOMING_NORMAL = {
  queue_id: "Q-1",
  queue_status: "Upcoming",
  customer_full_name: "Ana",
  customer_code: "CM1YE",
  pro_full_name: "",
  waiting_since: ago(5),
  in_session_since: "",
  service: "Haircut",
  position: 2,
};

const BOOKING_UPCOMING_WARNING = {
  queue_id: "Q-3",
  queue_status: "Upcoming",
  customer_full_name: "Carl",
  customer_code: "CM3AB",
  pro_full_name: "",
  waiting_since: ago(20),
  in_session_since: "",
  service: "Massage",
  position: 3,
};

const BOOKING_UPCOMING_URGENT = {
  queue_id: "Q-4",
  queue_status: "Upcoming",
  customer_full_name: "Diana",
  customer_code: "CM4CD",
  pro_full_name: "",
  waiting_since: ago(35),
  in_session_since: "",
  service: "Facial",
  position: 4,
};

function renderList(
  bookings = new List([BOOKING_IN_SESSION, BOOKING_UPCOMING_NORMAL]),
) {
  return render(<QueueList bookings={bookings} />);
}

describe("QueueList", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    jest.spyOn(Date, "now").mockReturnValue(NOW);
    window.HTMLElement.prototype.scrollIntoView = jest.fn();
  });
  afterEach(() => {
    jest.restoreAllMocks();
  });

  describe("section grouping", () => {
    it("renders In session section when there are in-session bookings", () => {
      renderList();
      expect(screen.getByText("In session")).toBeInTheDocument();
    });
    it("renders Upcoming section when there are upcoming bookings", () => {
      renderList();
      expect(screen.getByText("Upcoming")).toBeInTheDocument();
    });
    it("omits In session when none", () => {
      renderList(new List([BOOKING_UPCOMING_NORMAL]));
      expect(screen.queryByText("In session")).not.toBeInTheDocument();
    });
    it("omits Upcoming when none", () => {
      renderList(new List([BOOKING_IN_SESSION]));
      expect(screen.queryByText("Upcoming")).not.toBeInTheDocument();
    });
  });

  describe("booking row content", () => {
    it("shows customer full name", () => {
      renderList();
      expect(screen.getByText("Ben")).toBeInTheDocument();
      expect(screen.getByText("Ana")).toBeInTheDocument();
    });
    it("shows customer code", () => {
      renderList();
      expect(screen.getByText("#CXXJ2")).toBeInTheDocument();
    });
    it("shows service name", () => {
      renderList();
      expect(screen.getByText("Hair coloring")).toBeInTheDocument();
      expect(screen.getByText("Haircut")).toBeInTheDocument();
    });
    it("shows pro full name when present", () => {
      renderList();
      expect(screen.getByText("Perry Connelly")).toBeInTheDocument();
    });
    it("hides pro name when empty", () => {
      renderList(new List([BOOKING_UPCOMING_NORMAL]));
      expect(screen.queryByText("Perry Connelly")).not.toBeInTheDocument();
    });
    it("shows position number", () => {
      renderList(new List([BOOKING_IN_SESSION]));
      expect(screen.getByText("#1")).toBeInTheDocument();
    });
  });

  describe("waiting time warning", () => {
    it("no warning under 15 minutes", () => {
      renderList(new List([BOOKING_UPCOMING_NORMAL]));
      expect(screen.queryByText(/^\d+m$/)).not.toBeInTheDocument();
    });
    it("warning 15\u201329m", () => {
      renderList(new List([BOOKING_UPCOMING_WARNING]));
      expect(screen.getByText("20m")).toBeInTheDocument();
    });
    it("urgent \u226530m", () => {
      renderList(new List([BOOKING_UPCOMING_URGENT]));
      expect(screen.getByText("35m")).toBeInTheDocument();
    });
    it("never shows on in-session rows", () => {
      renderList(new List([BOOKING_IN_SESSION]));
      expect(screen.queryByText(/^\d+m$/)).not.toBeInTheDocument();
    });
  });

  describe("empty state", () => {
    it("renders 'No one in queue' when bookings is empty", () => {
      render(<QueueList bookings={new List([])} />);
      expect(screen.getByText(/no one in queue/i)).toBeInTheDocument();
    });
  });
});
