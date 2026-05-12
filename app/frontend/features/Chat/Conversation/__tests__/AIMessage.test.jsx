import { render, screen } from "@testing-library/react";
import { AIMessage } from "../AIMessage";
import { AutocompleteProvider } from "../../AutocompleteContext";

function renderAIMessage(props = {}) {
  const defaultProps = {
    message: { text: "Hello from AI", time: new Date().toISOString() },
  };
  return render(
    <AutocompleteProvider>
      <AIMessage {...defaultProps} {...props} />
    </AutocompleteProvider>,
  );
}

describe("AIMessage", () => {
  it("renders the message text", () => {
    renderAIMessage();
    expect(screen.getByText("Hello from AI")).toBeInTheDocument();
  });

  it("renders the timestamp", () => {
    renderAIMessage();
    expect(screen.getByText(/ago|just now|today/i)).toBeInTheDocument();
  });

  it("does not render the avatar by default", () => {
    renderAIMessage();
    expect(screen.queryByText("AI")).not.toBeInTheDocument();
  });

  it("renders the avatar when avatar prop is true", () => {
    renderAIMessage({ avatar: true });
    expect(screen.getByText("AI")).toBeInTheDocument();
  });
});
