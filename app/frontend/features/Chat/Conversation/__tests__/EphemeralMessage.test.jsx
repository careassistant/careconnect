import { render, screen, act } from "@testing-library/react";
import { EphemeralMessage } from "../EphemeralMessage";

const makeMessage = (text) => ({
  id: "ephemeral-1",
  text,
  content: { status: "ephemeral" },
  time: Date.now(),
});

describe("EphemeralMessage", () => {
  it("renders the message text", () => {
    render(<EphemeralMessage message={makeMessage("Queuing the customer now...")} />);
    expect(screen.getByText("Queuing the customer now...")).toBeInTheDocument();
  });

  it("applies animate-pulse to the text", () => {
    render(<EphemeralMessage message={makeMessage("Processing...")} />);
    const text = screen.getByText("Processing...");
    expect(text).toHaveClass("animate-pulse");
  });

  it("does not render a timestamp", () => {
    render(<EphemeralMessage message={makeMessage("Processing...")} />);
    // RelativeTime renders a <time> element — ephemeral messages must not have one
    expect(document.querySelector("time")).toBeNull();
  });

  const makeStepsMessage = (steps) => ({
    id: "ephemeral-steps",
    content: { status: "ephemeral", steps },
    time: Date.now(),
  });

  const threeSteps = [
    { type: "thought", text: "Checking the queue" },
    { type: "action", arguments: { goal: "list_queue" } },
    { type: "observation", content: "1 waiting", success: true },
  ];

  describe("step-at-a-time iteration", () => {
    beforeEach(() => jest.useFakeTimers());
    afterEach(() => jest.useRealTimers());

    it("shows one step at a time, advancing every 3s", () => {
      render(<EphemeralMessage message={makeStepsMessage(threeSteps)} />);

      expect(screen.getByText("Checking the queue")).toBeInTheDocument();
      expect(screen.queryByText("list_queue")).not.toBeInTheDocument();

      act(() => jest.advanceTimersByTime(3000));
      expect(screen.queryByText("Checking the queue")).not.toBeInTheDocument();
      expect(screen.getByText("list_queue")).toBeInTheDocument();

      act(() => jest.advanceTimersByTime(3000));
      expect(screen.getByText("1 waiting")).toBeInTheDocument();
    });

    it("stays on the last step once reached", () => {
      render(<EphemeralMessage message={makeStepsMessage(threeSteps)} />);

      for (let i = 0; i < 5; i += 1) {
        act(() => jest.advanceTimersByTime(3000));
      }
      expect(screen.getByText("1 waiting")).toBeInTheDocument();
    });

    it("resumes advancing when new steps arrive cumulatively", () => {
      const { rerender } = render(
        <EphemeralMessage message={makeStepsMessage(threeSteps.slice(0, 1))} />,
      );

      act(() => jest.advanceTimersByTime(3000 * 2));
      expect(screen.getByText("Checking the queue")).toBeInTheDocument();

      rerender(<EphemeralMessage message={makeStepsMessage(threeSteps)} />);
      act(() => jest.advanceTimersByTime(3000));
      expect(screen.getByText("list_queue")).toBeInTheDocument();

      act(() => jest.advanceTimersByTime(3000));
      expect(screen.getByText("1 waiting")).toBeInTheDocument();
    });

    it("exposes screen-reader labels for step category and observation outcome", () => {
      render(<EphemeralMessage message={makeStepsMessage(threeSteps)} />);

      expect(screen.getByText("Thinking:")).toBeInTheDocument();

      act(() => jest.advanceTimersByTime(3000));
      expect(screen.getByText("Action:")).toBeInTheDocument();

      act(() => jest.advanceTimersByTime(3000));
      expect(screen.getByText("Observation succeeded:")).toBeInTheDocument();
    });
  });

  it("falls back to message.text when there are no steps", () => {
    render(<EphemeralMessage message={makeMessage("Processing...")} />);
    expect(screen.getByText("Processing...")).toBeInTheDocument();
  });

  it("labels a failed observation for screen readers", () => {
    render(
      <EphemeralMessage
        message={makeStepsMessage([{ type: "observation", content: "not found", success: false }])}
      />,
    );
    expect(screen.getByText("Observation failed:")).toBeInTheDocument();
  });
});
