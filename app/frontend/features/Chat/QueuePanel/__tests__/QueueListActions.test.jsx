import { render, screen, fireEvent, act } from "@testing-library/react";
import { List } from "immutable";
import { QueueList } from "../QueueList";

const UPCOMING = {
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

const IN_SESSION = {
  queue_id: "Q-2",
  queue_status: "In session",
  customer_full_name: "Ben",
  customer_code: "CM2",
  pro_code: "P-1",
  pro_full_name: "Alice Cruz",
  waiting_since: "",
  in_session_since: new Date("2026-04-20T09:00:00Z").toISOString(),
  service: "Massage",
  position: 1,
};

const SERVICES = [
  { id: "SVC-1", name: "Deluxe Cut", price: { cents: 15000, currency_iso: "PHP" } },
];

const PROVIDERS = [
  { id: "PRO-2", code: "PRO-2", name: "Dr. Santos", availability: "available" },
];

function swipeLeft(name) {
  const el = screen.getByText(name);
  act(() => fireEvent.pointerDown(el, { clientX: 300, pointerId: 1, button: 0, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerMove(el, { clientX: 50, pointerId: 1, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerUp(el, { clientX: 50, pointerId: 1, button: 0, buttons: 0, isPrimary: true }));
}

function swipeRight(name) {
  const el = screen.getByText(name);
  act(() => fireEvent.pointerDown(el, { clientX: 50, pointerId: 1, button: 0, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerMove(el, { clientX: 300, pointerId: 1, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerUp(el, { clientX: 300, pointerId: 1, button: 0, buttons: 0, isPrimary: true }));
}

function renderList(bookings, updateSession) {
  render(
    <QueueList
      bookings={new List(bookings)}
      services={SERVICES}
      providers={PROVIDERS}
      updateSession={updateSession}
    />,
  );
}

describe("QueueList queue actions", () => {
  beforeEach(() => {
    jest.useFakeTimers();
    jest.setSystemTime(new Date("2026-04-20T10:00:00Z"));
  });
  afterEach(() => jest.useRealTimers());

  it("opens StartSessionSheet on swipe-left of the first upcoming row", () => {
    renderList([UPCOMING], jest.fn().mockResolvedValue({}));
    swipeLeft("Ana");
    act(() => jest.advanceTimersByTime(220));
    expect(screen.getByRole("button", { name: /deluxe cut/i })).toBeInTheDocument();
  });

  it("starts a session via the service picker after swiping the first row", () => {
    const updateSession = jest.fn().mockResolvedValue({});
    renderList([UPCOMING], updateSession);

    swipeLeft("Ana");
    act(() => jest.advanceTimersByTime(220));

    fireEvent.click(screen.getByRole("button", { name: /deluxe cut/i }));
    fireEvent.click(screen.getByRole("button", { name: /^start$/i }));

    expect(updateSession).toHaveBeenCalledWith("Q-1", {
      op: "start",
      provider_code: "P-1",
      service_codes: ["SVC-1"],
    });
  });

  it("cancels a booking via swipe right", () => {
    const updateSession = jest.fn().mockResolvedValue({});
    renderList([UPCOMING], updateSession);

    swipeRight("Ana");
    act(() => jest.advanceTimersByTime(220));

    expect(updateSession).toHaveBeenCalledWith("Q-1", {
      op: "cancel",
      customer_code: "CM1",
    });
  });

  it("finishes a session via swipe-left on an in-session row (after confirming)", () => {
    const updateSession = jest.fn().mockResolvedValue({});
    renderList([IN_SESSION], updateSession);

    swipeLeft("Ben");
    act(() => jest.advanceTimersByTime(220));

    // Confirmation dialog appears — click Finish
    fireEvent.click(screen.getByRole("button", { name: /^finish$/i }));

    expect(updateSession).toHaveBeenCalledWith("Q-2", { op: "finish" });
  });

  it("opens the transfer sheet (Transfer title) on swipe-left of a non-first upcoming row", () => {
    const second = { ...UPCOMING, queue_id: "Q-3", customer_full_name: "Carlos", position: 2 };
    renderList([UPCOMING, second], jest.fn().mockResolvedValue({}));

    swipeLeft("Carlos");
    act(() => jest.advanceTimersByTime(220));

    expect(screen.getByText("Transfer")).toBeInTheDocument();
  });

  it("dismisses the sheet after selecting a provider in transfer-only mode", () => {
    const updateSession = jest.fn().mockResolvedValue({});
    const second = { ...UPCOMING, queue_id: "Q-3", customer_full_name: "Carlos", position: 2 };
    renderList([UPCOMING, second], updateSession);

    swipeLeft("Carlos");
    act(() => jest.advanceTimersByTime(220));

    fireEvent.click(screen.getByRole("button", { name: /dr\. santos/i }));

    expect(updateSession).toHaveBeenCalledWith("Q-3", {
      op: "transfer",
      customer_code: "CM1",
      provider_code: "PRO-2",
    });
    expect(screen.queryByText("Transfer")).not.toBeInTheDocument();
  });
});
