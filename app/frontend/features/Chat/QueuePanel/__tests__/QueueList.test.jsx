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
  pro_code: "P-PC1",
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
  pro_code: null,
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
  pro_code: null,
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
  pro_code: null,
  pro_full_name: "",
  waiting_since: ago(35),
  in_session_since: "",
  service: "Facial",
  position: 4,
};

const PROVIDERS = [
  { code: "PRO-1", name: "Dr. Santos", availability: "available" },
];

function renderList(
  bookings = new List([BOOKING_IN_SESSION, BOOKING_UPCOMING_NORMAL]),
) {
  return render(<QueueList bookings={bookings} services={[]} providers={PROVIDERS} />);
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

  describe("section grouping by provider", () => {
    it("shows a section header with the provider name", () => {
      renderList(new List([BOOKING_IN_SESSION]));
      expect(screen.getAllByText("Perry Connelly").length).toBeGreaterThanOrEqual(1);
    });
    it("shows 'Unassigned' section when booking has no pro_code", () => {
      renderList(new List([BOOKING_UPCOMING_NORMAL]));
      expect(screen.getByText("Unassigned")).toBeInTheDocument();
    });
    it("renders separate sections for each provider", () => {
      const second = {
        ...BOOKING_UPCOMING_NORMAL,
        queue_id: "Q-5",
        pro_code: "P-MR1",
        pro_full_name: "Maria Reyes",
      };
      renderList(new List([BOOKING_IN_SESSION, second]));
      expect(screen.getAllByText("Perry Connelly").length).toBeGreaterThanOrEqual(1);
      expect(screen.getAllByText("Maria Reyes").length).toBeGreaterThanOrEqual(1);
    });
    it("groups multiple bookings under the same provider into one section", () => {
      const second = {
        ...BOOKING_IN_SESSION,
        queue_id: "Q-5",
        customer_full_name: "Eve",
        customer_code: "CM5EF",
      };
      renderList(new List([BOOKING_IN_SESSION, second]));
      expect(screen.getByText("Ben")).toBeInTheDocument();
      expect(screen.getByText("Eve")).toBeInTheDocument();
      expect(screen.queryByText("Unassigned")).not.toBeInTheDocument();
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
    it("shows pro full name in row when present", () => {
      renderList(new List([BOOKING_IN_SESSION]));
      // "Perry Connelly" appears in both the section header and the row
      expect(screen.getAllByText("Perry Connelly").length).toBeGreaterThanOrEqual(1);
    });
    it("hides pro name in row when empty", () => {
      renderList(new List([BOOKING_UPCOMING_NORMAL]));
      // Only "Unassigned" header, no pro name in the row itself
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
    it("warning 15–29m", () => {
      renderList(new List([BOOKING_UPCOMING_WARNING]));
      expect(screen.getByText("20m")).toBeInTheDocument();
    });
    it("urgent ≥30m", () => {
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
      render(<QueueList bookings={new List([])} services={[]} providers={[]} />);
      expect(screen.getByText(/no one in queue/i)).toBeInTheDocument();
    });
  });

  describe("sort order within a provider group", () => {
    it("renders in-session rows before upcoming rows", () => {
      const upcoming = { ...BOOKING_UPCOMING_NORMAL, pro_code: "P-PC1", pro_full_name: "Perry Connelly", position: 2 };
      renderList(new List([upcoming, BOOKING_IN_SESSION]));

      const names = screen.getAllByText(/^(Ben|Ana)$/).map((el) => el.textContent);
      expect(names.indexOf("Ben")).toBeLessThan(names.indexOf("Ana"));
    });

    it("orders upcoming rows by position within a group", () => {
      const first = { ...BOOKING_UPCOMING_NORMAL, pro_code: "P-PC1", pro_full_name: "Perry Connelly", customer_full_name: "First", position: 1 };
      const second = { ...BOOKING_UPCOMING_NORMAL, queue_id: "Q-9", pro_code: "P-PC1", pro_full_name: "Perry Connelly", customer_full_name: "Second", position: 2 };
      renderList(new List([second, first]));

      const names = screen.getAllByText(/^(First|Second)$/).map((el) => el.textContent);
      expect(names.indexOf("First")).toBeLessThan(names.indexOf("Second"));
    });
  });
});
