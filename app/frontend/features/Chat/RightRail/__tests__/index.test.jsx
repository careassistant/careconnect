import { act, render, screen, fireEvent } from "@testing-library/react";
import { useEffect } from "react";
import { List } from "immutable";
import { MemoryRouter, Routes, Route, useLocation } from "react-router-dom";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { RightRail } from "../index";

function ContextSeeder({ seed, children }) {
  const { setCustomers, setOrders, setProviders, setBookings } = useCareApp();
  useEffect(() => {
    if (seed?.customers) setCustomers(seed.customers);
    if (seed?.orders) setOrders(seed.orders);
    if (seed?.providers) setProviders(seed.providers);
    if (seed?.bookings) setBookings(seed.bookings);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

function LocationProbe() {
  const loc = useLocation();
  return <div data-testid="loc">{loc.pathname}</div>;
}

function renderRail({ initialPath = "/", seed } = {}) {
  return render(
    <MemoryRouter initialEntries={[initialPath]}>
      <CareAppProvider>
        <ContextSeeder seed={seed}>
          <Routes>
            <Route
              path="*"
              element={
                <>
                  <RightRail />
                  <LocationProbe />
                </>
              }
            />
          </Routes>
        </ContextSeeder>
      </CareAppProvider>
    </MemoryRouter>,
  );
}

const WAITING_CUSTOMERS = new List([
  {
    id: 1,
    name: "A",
    bookings: [{ queue_status: "Upcoming", queue_id: "Q-1" }],
  },
  {
    id: 2,
    name: "B",
    bookings: [{ queue_status: "In session", queue_id: "Q-2" }],
  },
]);

const CHECKING_OUT = new List([
  {
    id: 1,
    status: "checking_out",
    total: { cents: 100, currency_iso: "PHP" },
    customer: { name: "X" },
  },
]);

const PROVIDERS = new List([
  { id: "p1", name: "P1", availability: "available", in_progress_queue: null },
]);

describe("RightRail", () => {
  it("renders four rail icons (Queue, Register, Providers, Bookings)", () => {
    renderRail();
    expect(screen.getByRole("link", { name: /queue/i })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: /register/i })).toBeInTheDocument();
    expect(
      screen.getByRole("link", { name: /providers/i }),
    ).toBeInTheDocument();
    expect(
      screen.getByRole("link", { name: /bookings/i }),
    ).toBeInTheDocument();
  });

  it("does not render a close button when route is /", () => {
    renderRail();
    expect(
      screen.queryByRole("button", { name: /close/i }),
    ).not.toBeInTheDocument();
  });

  it("renders a close button when route is /queue", () => {
    renderRail({ initialPath: "/queue" });
    expect(
      screen.getByRole("button", { name: /close panel/i }),
    ).toBeInTheDocument();
  });

  it("shows queue badge when customers have matching bookings", () => {
    renderRail({ seed: { customers: WAITING_CUSTOMERS } });
    const queueLink = screen.getByRole("link", { name: /queue/i });
    expect(queueLink).toHaveTextContent("2");
  });

  it("shows register badge when orders are checking out", () => {
    renderRail({ seed: { orders: CHECKING_OUT } });
    const regLink = screen.getByRole("link", { name: /register/i });
    expect(regLink).toHaveTextContent("1");
  });

  it("shows providers badge", () => {
    renderRail({ seed: { providers: PROVIDERS } });
    const provLink = screen.getByRole("link", { name: /providers/i });
    expect(provLink).toHaveTextContent("1");
  });

  it("shows a bookings badge counting visible bookings in the next 7 days", () => {
    const now = new Date();
    const bookings = new List([
      // Visible booking within 7-day window (should be included)
      { event_id: "Q1", status: "tentative", starts_at: new Date(now.getTime() + 3 * 24 * 60 * 60 * 1000).toISOString() },
      // Visible booking beyond 7 days (should be excluded)
      { event_id: "Q2", status: "tentative", starts_at: new Date(now.getTime() + 10 * 24 * 60 * 60 * 1000).toISOString() },
      // Visible booking in the past (should be excluded - this is the bug fix)
      { event_id: "Q3", status: "tentative", starts_at: new Date(now.getTime() - 7 * 24 * 60 * 60 * 1000).toISOString() },
      // Not visible (should be excluded)
      { event_id: "Q4", status: "upcoming", starts_at: new Date().toISOString() }, // no checkin_at, excluded
    ]);
    renderRail({ seed: { bookings } });
    const bookingsLink = screen.getByRole("link", { name: /bookings/i });
    expect(bookingsLink).toHaveTextContent("1");
  });

  it("navigates to / when the close button is clicked", () => {
    renderRail({ initialPath: "/queue" });
    fireEvent.click(screen.getByRole("button", { name: /close panel/i }));
    expect(screen.getByTestId("loc")).toHaveTextContent("/");
  });

  it("navigates to / when Esc is pressed while aside is open", () => {
    renderRail({ initialPath: "/queue" });
    act(() => {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
    });
    expect(screen.getByTestId("loc")).toHaveTextContent("/");
  });
});
