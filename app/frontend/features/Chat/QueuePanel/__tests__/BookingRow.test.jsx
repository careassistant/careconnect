import { render, screen, fireEvent, act } from "@testing-library/react";
import { DndContext } from "@dnd-kit/core";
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
  in_session_since: new Date().toISOString(),
};

function fireRAF() {
  const callbacks = window.__rafQueue || [];
  window.__rafQueue = [];
  callbacks.forEach((cb) => cb(performance.now()));
}

function renderRow(props = {}) {
  const defaults = {
    booking: UPCOMING,
    canStart: true,
    onStart: jest.fn(),
    onCancel: jest.fn(),
  };
  const merged = { ...defaults, ...props };
  return {
    ...render(
      <DndContext>
        <BookingRow {...merged} />
      </DndContext>,
    ),
    props: merged,
  };
}

function holdBody(duration = 1151) {
  fireEvent.pointerDown(screen.getByText("Ana"), { clientX: 100 });
  act(() => {
    jest.advanceTimersByTime(duration);
    fireRAF();
  });
}

describe("BookingRow", () => {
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

  describe("hold-to-start", () => {
    it("calls onStart when the first row is held to completion", () => {
      const { props } = renderRow();
      holdBody();
      expect(props.onStart).toHaveBeenCalledWith(UPCOMING);
    });

    it("does not call onStart when canStart is false", () => {
      const { props } = renderRow({ canStart: false });
      holdBody();
      expect(props.onStart).not.toHaveBeenCalled();
    });

    it("does not call onStart for an in-session row", () => {
      const onStart = jest.fn();
      render(
        <DndContext>
          <BookingRow booking={IN_SESSION} canStart onStart={onStart} />
        </DndContext>,
      );
      fireEvent.pointerDown(screen.getByText("Ana"), { clientX: 100 });
      act(() => {
        jest.advanceTimersByTime(1151);
        fireRAF();
      });
      expect(onStart).not.toHaveBeenCalled();
    });
  });

  describe("swipe-left to cancel", () => {
    it("reveals the cancel control and hold-to-confirm calls onCancel", () => {
      const { props } = renderRow();

      const body = screen.getByText("Ana");
      fireEvent.pointerDown(body, { clientX: 200 });
      fireEvent.pointerMove(body, { clientX: 100 });

      const cancel = screen.getByRole("button", { name: /hold to cancel/i });
      fireEvent.pointerDown(cancel);
      act(() => {
        jest.advanceTimersByTime(1000);
        fireRAF();
      });

      expect(props.onCancel).toHaveBeenCalledWith(UPCOMING);
    });

    it("does not reveal a cancel control on in-session rows", () => {
      render(
        <DndContext>
          <BookingRow booking={IN_SESSION} />
        </DndContext>,
      );
      expect(
        screen.queryByRole("button", { name: /hold to cancel/i }),
      ).not.toBeInTheDocument();
    });
  });

  describe("transfer handle", () => {
    it("exposes a drag handle on upcoming rows", () => {
      renderRow();
      expect(
        screen.getByRole("button", { name: /drag to transfer/i }),
      ).toBeInTheDocument();
    });

    it("does not expose a drag handle on in-session rows", () => {
      render(
        <DndContext>
          <BookingRow booking={IN_SESSION} />
        </DndContext>,
      );
      expect(
        screen.queryByRole("button", { name: /drag to transfer/i }),
      ).not.toBeInTheDocument();
    });
  });
});
