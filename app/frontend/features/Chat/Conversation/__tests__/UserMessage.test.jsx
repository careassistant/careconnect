import { render, screen } from "@testing-library/react";
import { UserMessage } from "../UserMessage";

describe("UserMessage", () => {
  const message = { text: "Hello from user", time: new Date().toISOString() };

  it("renders the message text", () => {
    render(<UserMessage message={message} />);
    expect(screen.getByText("Hello from user")).toBeInTheDocument();
  });

  it("renders the timestamp", () => {
    render(<UserMessage message={message} />);
    expect(screen.getByText(/ago|just now/i)).toBeInTheDocument();
  });

  it("does not render the avatar by default", () => {
    render(<UserMessage message={message} />);
    expect(screen.queryByText("JD")).not.toBeInTheDocument();
  });

  it("renders the avatar when avatar prop is true", () => {
    render(<UserMessage message={message} avatar />);
    expect(screen.getByText("JD")).toBeInTheDocument();
  });

  it("right-aligns the message", () => {
    const { container } = render(<UserMessage message={message} />);
    const wrapper = container.firstChild.firstChild;
    expect(wrapper).toHaveClass("justify-end");
  });
});
