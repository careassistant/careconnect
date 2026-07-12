// app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx
import { act, render, screen } from "@testing-library/react";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { MicButton } from "../MicButton";

let mockCableConnected = true;
jest.mock("../../CareAppContext", () => ({
  useCareApp: () => ({ cableConnected: mockCableConnected }),
}));

let mockHookState;
let lastHookArgs;
jest.mock("../useSpeechToText", () => ({
  useSpeechToText: jest.fn((args) => {
    lastHookArgs = args;
    return mockHookState;
  }),
}));

function seedText(text) {
  const { $getRoot } = require("lexical");
  $getRoot.mockReturnValue({
    getTextContent: jest.fn(() => text),
    clear: jest.fn(),
    append: jest.fn(),
  });
}

function renderMic(props = {}) {
  return render(<MicButton {...props} />);
}

describe("MicButton", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    mockCableConnected = true;
    document.body.dataset.chatMic = "true";
    mockEditor.updateListeners.length = 0;
    mockEditor.registeredCommands.clear();
    seedText("");
    mockHookState = {
      supported: true,
      isListening: false,
      isFinalizing: false,
      amplitude: 0,
      start: jest.fn(),
      stop: jest.fn(),
      cancel: jest.fn(),
    };
  });

  it("renders null when speech-to-text is unsupported", () => {
    mockHookState.supported = false;
    const { container } = renderMic();
    expect(container).toBeEmptyDOMElement();
  });

  it("renders null when the chat-mic feature flag is disabled", () => {
    document.body.dataset.chatMic = "false";
    const { container } = renderMic();
    expect(container).toBeEmptyDOMElement();
  });

  it("renders a start-dictation button when idle", () => {
    renderMic();
    expect(screen.getByRole("button", { name: /start dictation/i })).toBeInTheDocument();
  });

  it("is disabled when the cable is disconnected", () => {
    mockCableConnected = false;
    renderMic();
    expect(screen.getByRole("button")).toBeDisabled();
  });

  it("is disabled while finalizing", () => {
    mockHookState.isFinalizing = true;
    renderMic();
    expect(screen.getByRole("button")).toBeDisabled();
  });

  it("is not disabled while listening (tap again to stop)", () => {
    mockHookState.isListening = true;
    renderMic();
    expect(screen.getByRole("button")).not.toBeDisabled();
  });

  it("captures the current editor text and calls start() on click when idle", () => {
    seedText("hello");
    renderMic();
    act(() => {
      screen.getByRole("button").click();
    });
    expect(mockHookState.start).toHaveBeenCalledTimes(1);
  });

  it("calls stop() on click when listening", () => {
    mockHookState.isListening = true;
    renderMic();
    act(() => {
      screen.getByRole("button").click();
    });
    expect(mockHookState.stop).toHaveBeenCalledTimes(1);
    expect(mockHookState.start).not.toHaveBeenCalled();
  });

  it("renders the waveform bars while listening", () => {
    mockHookState.isListening = true;
    renderMic();
    expect(screen.getByTestId("mic-waveform")).toBeInTheDocument();
  });

  it("notifies onListeningChange with isListening || isFinalizing", () => {
    const onListeningChange = jest.fn();
    mockHookState.isListening = true;
    renderMic({ onListeningChange });
    expect(onListeningChange).toHaveBeenLastCalledWith(true);
  });

  it("inserts dictated text appended after the existing active-line text", () => {
    const { $createTextNode } = require("lexical");
    seedText("typed prefix");
    renderMic();

    act(() => {
      screen.getByRole("button").click(); // captures base text "typed prefix", calls start()
    });
    act(() => {
      lastHookArgs.onTranscriptChange("dictated words", false);
    });

    expect($createTextNode).toHaveBeenLastCalledWith("typed prefix dictated words");
  });

  it("inserts dictated text alone when the active line was empty", () => {
    seedText("");
    const { $createTextNode } = require("lexical");
    renderMic();

    act(() => {
      screen.getByRole("button").click();
    });
    act(() => {
      lastHookArgs.onTranscriptChange("just this", true);
    });

    expect($createTextNode).toHaveBeenLastCalledWith("just this");
  });

  it("reports its cancel function via onCancelReady", () => {
    const onCancelReady = jest.fn();
    renderMic({ onCancelReady });
    expect(onCancelReady).toHaveBeenCalledWith(mockHookState.cancel);
  });

  it("passes onError through to the parent", () => {
    const onError = jest.fn();
    renderMic({ onError });
    act(() => {
      lastHookArgs.onError("Microphone permission denied");
    });
    expect(onError).toHaveBeenCalledWith("Microphone permission denied");
  });

  it("calls stop() once the cable disconnect persists past the debounce window", () => {
    jest.useFakeTimers();
    try {
      mockHookState.isListening = true;
      mockCableConnected = true;
      const { rerender } = renderMic();
      expect(mockHookState.stop).not.toHaveBeenCalled();

      mockCableConnected = false;
      rerender(<MicButton />);
      expect(mockHookState.stop).not.toHaveBeenCalled();

      act(() => jest.advanceTimersByTime(2500));
      expect(mockHookState.stop).toHaveBeenCalledTimes(1);
    } finally {
      jest.useRealTimers();
    }
  });

  it("does not call stop() when the cable reconnects before the debounce window elapses", () => {
    // Guards against ActionCable's ConnectionMonitor forcing a brief
    // reconnect (cableConnected flips false then true within ~1-2s) while
    // Whisper inference is running on the main thread — that transient
    // blip must not tear down an active recording.
    jest.useFakeTimers();
    try {
      mockHookState.isListening = true;
      mockCableConnected = true;
      const { rerender } = renderMic();

      mockCableConnected = false;
      rerender(<MicButton />);
      act(() => jest.advanceTimersByTime(1000));

      mockCableConnected = true;
      rerender(<MicButton />);
      act(() => jest.advanceTimersByTime(2500));

      expect(mockHookState.stop).not.toHaveBeenCalled();
    } finally {
      jest.useRealTimers();
    }
  });

  it("does not call stop() on mount just because cableConnected starts false", () => {
    mockHookState.isListening = false;
    mockCableConnected = false;
    renderMic();
    expect(mockHookState.stop).not.toHaveBeenCalled();
  });
});
