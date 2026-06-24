import { render, screen, fireEvent, act } from "@testing-library/react";
import { BookingRow } from "../BookingRow";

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
  ...UPCOMING,
  queue_id: "Q-2",
  queue_status: "In session",
  in_session_since: new Date("2026-04-20T09:00:00Z").toISOString(),
};

// @use-gesture/react binds onPointerMove/onPointerUp via React synthetic events (pointerCapture=true)
// Each event needs act() so React flushes pending state (dragX, settling) before next event fires
function swipeLeft(target) {
  act(() => fireEvent.pointerDown(target, { clientX: 300, pointerId: 1, button: 0, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerMove(target, { clientX: 50, pointerId: 1, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerUp(target, { clientX: 50, pointerId: 1, button: 0, buttons: 0, isPrimary: true }));
}

function swipeRight(target) {
  act(() => fireEvent.pointerDown(target, { clientX: 50, pointerId: 1, button: 0, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerMove(target, { clientX: 300, pointerId: 1, buttons: 1, isPrimary: true }));
  act(() => fireEvent.pointerUp(target, { clientX: 300, pointerId: 1, button: 0, buttons: 0, isPrimary: true }));
}

function renderRow(props = {}) {
  const defaults = {
    booking: UPCOMING,
    canStart: true,
    onStart: jest.fn(),
    onCancel: jest.fn(),
    onTransfer: undefined,
    onFinish: jest.fn(),
  };
  const merged = { ...defaults, ...props };
  return { ...render(<BookingRow {...merged} />), props: merged };
}

describe("BookingRow", () => {
  beforeEach(() => {
    jest.useFakeTimers();
    jest.setSystemTime(new Date("2026-04-20T10:00:00Z"));
  });
  afterEach(() => jest.useRealTimers());

  describe("display", () => {
    it("shows customer name and code", () => {
      renderRow();
      expect(screen.getByText("Ana")).toBeInTheDocument();
      expect(screen.getByText("#CM1")).toBeInTheDocument();
    });

    it("shows service name", () => {
      renderRow();
      expect(screen.getByText("Haircut")).toBeInTheDocument();
    });

    it("shows pro name when assigned", () => {
      renderRow();
      expect(screen.getByText("Alice Cruz")).toBeInTheDocument();
    });

    it("shows 'Upcoming' when no waiting_since", () => {
      renderRow();
      expect(screen.getByText("Upcoming")).toBeInTheDocument();
    });

    it("shows 'Since ...' for in-session rows", () => {
      renderRow({ booking: IN_SESSION });
      expect(screen.getByText(/^Since /)).toBeInTheDocument();
    });

    it("shows waiting time badge between 15 and 29 minutes", () => {
      const booking = { ...UPCOMING, waiting_since: new Date(Date.now() - 20 * 60000).toISOString() };
      renderRow({ booking });
      expect(screen.getByText("20m")).toBeInTheDocument();
    });

    it("shows waiting time badge at 30+ minutes", () => {
      const booking = { ...UPCOMING, waiting_since: new Date(Date.now() - 35 * 60000).toISOString() };
      renderRow({ booking });
      expect(screen.getByText("35m")).toBeInTheDocument();
    });

    it("shows no badge under 15 minutes", () => {
      const booking = { ...UPCOMING, waiting_since: new Date(Date.now() - 5 * 60000).toISOString() };
      renderRow({ booking });
      expect(screen.queryByText(/^\d+m$/)).not.toBeInTheDocument();
    });
  });

  describe("swipe left → onStart (canStart=true)", () => {
    it("calls onStart after swiping past the threshold", () => {
      const { props } = renderRow({ canStart: true });
      swipeLeft(screen.getByText("Ana"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onStart).toHaveBeenCalledWith(UPCOMING);
    });

    it("does not call onStart when canStart is false", () => {
      const { props } = renderRow({ canStart: false });
      swipeLeft(screen.getByText("Ana"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onStart).not.toHaveBeenCalled();
    });
  });

  describe("swipe left → onTransfer (!canStart + onTransfer provided)", () => {
    it("calls onTransfer when canStart=false and onTransfer is provided", () => {
      const onTransfer = jest.fn();
      renderRow({ canStart: false, onTransfer });
      swipeLeft(screen.getByText("Ana"));
      act(() => jest.advanceTimersByTime(220));
      expect(onTransfer).toHaveBeenCalledWith(UPCOMING);
    });

    it("does nothing on left swipe when canStart=false and no onTransfer", () => {
      const { props } = renderRow({ canStart: false, onTransfer: undefined });
      swipeLeft(screen.getByText("Ana"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onStart).not.toHaveBeenCalled();
      expect(props.onCancel).not.toHaveBeenCalled();
    });
  });

  describe("swipe right → onCancel", () => {
    it("calls onCancel after swiping right past the threshold", () => {
      const { props } = renderRow();
      swipeRight(screen.getByText("Ana"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onCancel).toHaveBeenCalledWith(UPCOMING);
    });

    it("does not trigger on a short swipe", () => {
      const { props } = renderRow();
      const target = screen.getByText("Ana");
      fireEvent.pointerDown(target, { clientX: 50, pointerId: 1, button: 0, buttons: 1, isPrimary: true });
      fireEvent.pointerMove(target, { clientX: 100, pointerId: 1, buttons: 1, isPrimary: true });
      fireEvent.pointerUp(target, { clientX: 100, pointerId: 1, button: 0, buttons: 0, isPrimary: true });
      act(() => jest.advanceTimersByTime(220));
      expect(props.onCancel).not.toHaveBeenCalled();
    });
  });

  describe("swipe left → onFinish (in-session)", () => {
    it("calls onFinish when swiping left on an in-session row", () => {
      const { props } = renderRow({ booking: IN_SESSION });
      swipeLeft(screen.getByText("Ana"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onFinish).toHaveBeenCalledWith(IN_SESSION);
    });

    it("does not call onCancel when swiping right on an in-session row", () => {
      const { props } = renderRow({ booking: IN_SESSION });
      swipeRight(screen.getByText("Ana"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onCancel).not.toHaveBeenCalled();
    });

    it("does not respond to gestures when onFinish is not provided", () => {
      const onStart = jest.fn();
      renderRow({ booking: IN_SESSION, onFinish: undefined, onStart });
      swipeLeft(screen.getByText("Ana"));
      act(() => jest.advanceTimersByTime(220));
      expect(onStart).not.toHaveBeenCalled();
    });
  });

  describe("busy state", () => {
    it("disables gestures when busy=true", () => {
      const { props } = renderRow({ busy: true });
      swipeLeft(screen.getByText("Ana"));
      act(() => jest.advanceTimersByTime(220));
      expect(props.onStart).not.toHaveBeenCalled();
    });
  });

  describe("swipe affordance hints", () => {
    it("shows cancel and action hints for an actionable upcoming row", () => {
      renderRow();
      expect(screen.getByTestId("swipe-hint-cancel")).toBeInTheDocument();
      expect(screen.getByTestId("swipe-hint-action")).toBeInTheDocument();
    });

    it("shows only the action (finish) hint for an in-session row", () => {
      renderRow({ booking: IN_SESSION });
      expect(screen.queryByTestId("swipe-hint-cancel")).not.toBeInTheDocument();
      expect(screen.getByTestId("swipe-hint-action")).toBeInTheDocument();
    });

    it("shows no hints when busy", () => {
      renderRow({ busy: true });
      expect(screen.queryByTestId("swipe-hint-cancel")).not.toBeInTheDocument();
      expect(screen.queryByTestId("swipe-hint-action")).not.toBeInTheDocument();
    });

    it("shows no action hint when there is no left-swipe action", () => {
      renderRow({ canStart: false, onTransfer: undefined });
      expect(screen.queryByTestId("swipe-hint-action")).not.toBeInTheDocument();
      expect(screen.getByTestId("swipe-hint-cancel")).toBeInTheDocument();
    });
  });
});
