import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { ParkedTasks } from "../ParkedTasks";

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
  it("lists the parked tasks under a waiting heading", () => {
    renderParkedTasks({
      tasks: [
        { id: 1, label: "Start Neil with Alice?", status: "parked" },
        { id: 2, label: "Cancel Bob's booking?", status: "parked" },
      ],
    });

    expect(screen.getByText("Start Neil with Alice?")).toBeInTheDocument();
    expect(screen.getByText("Cancel Bob's booking?")).toBeInTheDocument();
    expect(screen.getByText(/2 tasks waiting/i)).toBeInTheDocument();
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

  it("resumes the oldest parked task when Resume is clicked", async () => {
    const perform = jest.fn();
    const setSending = jest.fn();
    useCareApp.mockReturnValue({ perform, setSending, cableConnected: true });

    renderParkedTasks({
      tasks: [{ id: 1, label: "Start Neil?", status: "parked" }],
    });
    await userEvent.click(screen.getByRole("button", { name: /resume/i }));

    expect(setSending).toHaveBeenCalledWith("resume");
    expect(perform).toHaveBeenCalledWith("ask", { message: "resume" });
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
