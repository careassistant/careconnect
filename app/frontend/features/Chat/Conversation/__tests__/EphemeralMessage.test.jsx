import { render, screen } from "@testing-library/react";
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
    // MessageTime renders a <time> element — ephemeral messages must not have one
    expect(document.querySelector("time")).toBeNull();
  });

  const makeStepsMessage = (steps) => ({
    id: "ephemeral-steps",
    content: { status: "ephemeral", steps },
    time: Date.now(),
  });

  it("renders each trajectory step when content.steps is present", () => {
    render(
      <EphemeralMessage
        message={makeStepsMessage([
          { type: "thought", text: "Checking the queue" },
          { type: "action", tool: "list_queue", arguments: {} },
          { type: "observation", content: "1 waiting", success: true },
        ])}
      />
    );
    expect(screen.getByText("Checking the queue")).toBeInTheDocument();
    expect(screen.getByText("list_queue")).toBeInTheDocument();
  });

  it("falls back to message.text when there are no steps", () => {
    render(<EphemeralMessage message={makeMessage("Processing...")} />);
    expect(screen.getByText("Processing...")).toBeInTheDocument();
  });

  it("exposes screen-reader labels for step category and observation outcome", () => {
    render(
      <EphemeralMessage
        message={makeStepsMessage([
          { type: "thought", text: "Checking the queue" },
          { type: "action", tool: "list_queue", arguments: {} },
          { type: "observation", content: "1 waiting", success: true },
        ])}
      />,
    );
    expect(screen.getByText("Thinking:")).toBeInTheDocument();
    expect(screen.getByText("Action:")).toBeInTheDocument();
    expect(screen.getByText("Observation succeeded:")).toBeInTheDocument();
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
