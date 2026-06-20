import { render, screen, fireEvent, act } from "@testing-library/react";
import { List } from "immutable";
import { QueueList } from "../QueueList";

const BOOKING = {
  queue_id: "Q-1",
  queue_status: "Upcoming",
  customer_full_name: "Ana",
  customer_code: "CM1",
  pro_code: "P-1",
  pro_full_name: "Alice Cruz",
  waiting_since: "",
  in_session_since: "",
  service: "Haircut",
  position: 1,
};

const SERVICES = [
  {
    id: "SVC-1",
    name: "Deluxe Cut",
    price: { cents: 15000, currency_iso: "PHP" },
  },
];

function fireRAF() {
  const callbacks = window.__rafQueue || [];
  window.__rafQueue = [];
  callbacks.forEach((cb) => cb(performance.now()));
}

describe("QueueList queue actions", () => {
  beforeEach(() => {
    jest.useFakeTimers();
    jest.setSystemTime(new Date("2026-04-20T10:00:00Z"));
    window.__rafQueue = [];
    window.requestAnimationFrame = jest.fn((cb) => {
      window.__rafQueue.push(cb);
      return window.__rafQueue.length;
    });
    window.cancelAnimationFrame = jest.fn();
  });

  afterEach(() => {
    jest.useRealTimers();
    delete window.__rafQueue;
  });

  it("starts a session via the service picker after holding the first row", () => {
    const updateSession = jest.fn().mockResolvedValue({});
    render(
      <QueueList
        bookings={new List([BOOKING])}
        services={SERVICES}
        updateSession={updateSession}
      />,
    );

    // Hold the first (next-up) row to completion.
    fireEvent.pointerDown(screen.getByText("Ana"), { clientX: 100 });
    act(() => {
      jest.advanceTimersByTime(1151);
      fireRAF();
    });

    // Pick the service and confirm.
    fireEvent.click(screen.getByRole("button", { name: /deluxe cut/i }));
    fireEvent.click(screen.getByRole("button", { name: /^start$/i }));

    expect(updateSession).toHaveBeenCalledWith("Q-1", {
      op: "start",
      provider_code: "P-1",
      service_codes: ["SVC-1"],
    });
  });

  it("cancels a session via swipe + hold-to-confirm", () => {
    const updateSession = jest.fn().mockResolvedValue({});
    render(
      <QueueList
        bookings={new List([BOOKING])}
        services={SERVICES}
        updateSession={updateSession}
      />,
    );

    const body = screen.getByText("Ana");
    fireEvent.pointerDown(body, { clientX: 200 });
    fireEvent.pointerMove(body, { clientX: 100 });

    fireEvent.pointerDown(
      screen.getByRole("button", { name: /hold to cancel/i }),
    );
    act(() => {
      jest.advanceTimersByTime(1000);
      fireRAF();
    });

    expect(updateSession).toHaveBeenCalledWith("Q-1", {
      op: "cancel",
      customer_code: "CM1",
    });
  });
});
