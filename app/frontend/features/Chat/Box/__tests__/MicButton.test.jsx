import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MicButton } from "../MicButton";

// State + transcript wiring moved to useDictation (see useDictation.test.js);
// MicButton is now a dumb trigger.
describe("MicButton", () => {
  beforeEach(() => {
    document.body.dataset.chatMic = "true";
  });

  it("renders null when speech-to-text is unsupported", () => {
    const { container } = render(
      <MicButton supported={false} onPress={jest.fn()} />,
    );
    expect(container).toBeEmptyDOMElement();
  });

  it("renders null when the chat-mic feature flag is disabled", () => {
    document.body.dataset.chatMic = "false";
    const { container } = render(<MicButton supported onPress={jest.fn()} />);
    expect(container).toBeEmptyDOMElement();
  });

  it("renders a start-dictation button", () => {
    render(<MicButton supported onPress={jest.fn()} />);
    expect(
      screen.getByRole("button", { name: /start dictation/i }),
    ).toBeInTheDocument();
  });

  it("calls onPress on click", async () => {
    const onPress = jest.fn();
    render(<MicButton supported onPress={onPress} />);
    await userEvent.click(screen.getByRole("button"));
    expect(onPress).toHaveBeenCalledTimes(1);
  });

  it("is disabled when the disabled prop is set", () => {
    render(<MicButton supported disabled onPress={jest.fn()} />);
    expect(screen.getByRole("button")).toBeDisabled();
  });
});
