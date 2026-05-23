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
});
