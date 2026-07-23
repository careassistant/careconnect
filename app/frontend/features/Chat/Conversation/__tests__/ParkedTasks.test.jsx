import { act, fireEvent, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { ParkedTasks } from "../ParkedTasks";

// Flush the fake requestAnimationFrame queue the hold gesture drives — same
// pattern as Box/__tests__/useHoldGesture.test.jsx.
function fireRAF() {
  const callbacks = window.__rafQueue || [];
  window.__rafQueue = [];
  callbacks.forEach((cb) => cb(performance.now()));
}

// useCareApp is the send seam — mock it the same way AIMessage.test does
// (jest matches by resolved file path, so this covers the component's
// "@/features/Chat/CareAppContext" import too).
jest.mock("../../CareAppContext", () => ({
  useCareApp: jest.fn(() => ({
    perform: jest.fn(),
    setSending: jest.fn(),
    cableConnected: true,
  })),
}));

import { useCareApp } from "../../CareAppContext";

function renderParkedTasks(props = {}) {
  return render(<ParkedTasks tasks={[]} {...props} />);
}

beforeEach(() => {
  jest.clearAllMocks();
  useCareApp.mockReturnValue({
    perform: jest.fn(),
    setSending: jest.fn(),
    cableConnected: true,
  });
});

describe("ParkedTasks", () => {
  it("counts every waiting task but shows only the first (Resume-target) row", () => {
    renderParkedTasks({
      tasks: [
        { id: 1, label: "Start Neil with Alice?", status: "parked" },
        { id: 2, label: "Cancel Bob's booking?", status: "parked" },
      ],
    });

    // Heading reflects the total still waiting…
    expect(screen.getByText(/2 tasks waiting/i)).toBeInTheDocument();
    // …but only the first parked row (the one Resume picks up) is rendered.
    expect(screen.getByText("Start Neil with Alice?")).toBeInTheDocument();
    expect(screen.queryByText("Cancel Bob's booking?")).not.toBeInTheDocument();
  });

  it("uses the singular heading for one parked task", () => {
    renderParkedTasks({
      tasks: [{ id: 1, label: "Start Neil?", status: "parked" }],
    });

    expect(screen.getByText(/1 task waiting/i)).toBeInTheDocument();
  });

  it("renders nothing when no task is parked", () => {
    const { container } = renderParkedTasks({
      tasks: [
        { id: 1, label: "queue Mark", status: "active" },
        { id: 2, label: "old thing", status: "done" },
      ],
    });

    expect(container).toBeEmptyDOMElement();
  });

  it("renders nothing when tasks is missing", () => {
    const { container } = render(<ParkedTasks />);
    expect(container).toBeEmptyDOMElement();
  });

  it("resumes the oldest parked task when Resume is held to completion", () => {
    jest.useFakeTimers();
    jest.setSystemTime(new Date("2026-04-20T10:00:00Z"));
    window.__rafQueue = [];
    window.requestAnimationFrame = jest.fn((cb) => {
      window.__rafQueue.push(cb);
      return window.__rafQueue.length;
    });
    window.cancelAnimationFrame = jest.fn();

    try {
      const perform = jest.fn();
      const setSending = jest.fn();
      useCareApp.mockReturnValue({ perform, setSending, cableConnected: true });

      renderParkedTasks({
        tasks: [{ id: 1, label: "Start Neil?", status: "parked" }],
      });
      const button = screen.getByRole("button", { name: /resume/i });

      // A quick press that never completes the hold must NOT resume.
      act(() => {
        fireEvent.pointerDown(button);
      });
      act(() => {
        jest.advanceTimersByTime(400);
        fireRAF();
      });
      expect(perform).not.toHaveBeenCalled();

      // Holding past the 1s duration completes and resumes.
      act(() => {
        jest.advanceTimersByTime(800);
        fireRAF();
      });

      expect(setSending).toHaveBeenCalledWith("resume");
      expect(perform).toHaveBeenCalledWith("ask", { message: "resume" });
    } finally {
      jest.useRealTimers();
      delete window.__rafQueue;
    }
  });

  it("disables Resume while the cable is disconnected", async () => {
    const perform = jest.fn();
    useCareApp.mockReturnValue({
      perform,
      setSending: jest.fn(),
      cableConnected: false,
    });

    renderParkedTasks({
      tasks: [{ id: 1, label: "Start Neil?", status: "parked" }],
    });
    const button = screen.getByRole("button", { name: /resume/i });

    expect(button).toBeDisabled();
    await userEvent.click(button);
    expect(perform).not.toHaveBeenCalled();
  });
});
