import { act, render, screen } from "@testing-library/react";
import { MicErrorBanner } from "../MicErrorBanner";

describe("MicErrorBanner", () => {
  beforeEach(() => {
    jest.useFakeTimers();
  });

  afterEach(() => {
    jest.useRealTimers();
  });

  it("renders nothing when there is no message", () => {
    const { container } = render(<MicErrorBanner message={null} />);
    expect(container).toBeEmptyDOMElement();
  });

  it("renders the message when present", () => {
    render(<MicErrorBanner message="Microphone permission denied" />);
    expect(screen.getByText("Microphone permission denied")).toBeInTheDocument();
  });

  it("calls onDismiss automatically after 4 seconds", () => {
    const onDismiss = jest.fn();
    render(<MicErrorBanner message="No microphone found" onDismiss={onDismiss} />);
    expect(onDismiss).not.toHaveBeenCalled();
    act(() => {
      jest.advanceTimersByTime(4000);
    });
    expect(onDismiss).toHaveBeenCalledTimes(1);
  });

  it("does not call onDismiss if the message clears before the timeout", () => {
    const onDismiss = jest.fn();
    const { rerender } = render(
      <MicErrorBanner message="Transcription failed" onDismiss={onDismiss} />,
    );
    rerender(<MicErrorBanner message={null} onDismiss={onDismiss} />);
    act(() => {
      jest.advanceTimersByTime(4000);
    });
    expect(onDismiss).not.toHaveBeenCalled();
  });
});
