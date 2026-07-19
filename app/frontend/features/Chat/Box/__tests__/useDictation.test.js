import { renderHook, act } from "@testing-library/react";
import { useDictation } from "../useDictation";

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

describe("useDictation", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    mockCableConnected = true;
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

  it("derives dictating from isListening || isFinalizing", () => {
    mockHookState.isFinalizing = true;
    const { result } = renderHook(() => useDictation());
    expect(result.current.dictating).toBe(true);
    expect(result.current.finalizing).toBe(true);
  });

  it("is not dictating when idle", () => {
    const { result } = renderHook(() => useDictation());
    expect(result.current.dictating).toBe(false);
  });

  it("start() captures base text and starts recording", () => {
    seedText("typed prefix");
    const { result } = renderHook(() => useDictation());
    act(() => result.current.start());
    expect(mockHookState.start).toHaveBeenCalledTimes(1);
  });

  it("appends dictated text after the captured base text", () => {
    const { $createTextNode } = require("lexical");
    seedText("typed prefix");
    const { result } = renderHook(() => useDictation());
    act(() => result.current.start());
    act(() => lastHookArgs.onTranscriptChange("dictated words", false));
    expect($createTextNode).toHaveBeenLastCalledWith(
      "typed prefix dictated words",
    );
  });

  it("inserts dictated text alone when the editor was empty", () => {
    const { $createTextNode } = require("lexical");
    seedText("");
    const { result } = renderHook(() => useDictation());
    act(() => result.current.start());
    act(() => lastHookArgs.onTranscriptChange("just this", true));
    expect($createTextNode).toHaveBeenLastCalledWith("just this");
  });

  it("discard() cancels and restores the pre-dictation base text", () => {
    const { $createTextNode } = require("lexical");
    seedText("keep me");
    const { result } = renderHook(() => useDictation());
    act(() => result.current.start());
    act(() => lastHookArgs.onTranscriptChange("noise", false));
    act(() => result.current.discard());
    expect(mockHookState.cancel).toHaveBeenCalledTimes(1);
    expect($createTextNode).toHaveBeenLastCalledWith("keep me");
  });

  it("cancel() tears down without restoring text", () => {
    const { $createTextNode } = require("lexical");
    seedText("typed");
    const { result } = renderHook(() => useDictation());
    act(() => result.current.start());
    $createTextNode.mockClear();
    act(() => result.current.cancel());
    expect(mockHookState.cancel).toHaveBeenCalledTimes(1);
    expect($createTextNode).not.toHaveBeenCalled();
  });

  it("passes onError through to useSpeechToText", () => {
    const onError = jest.fn();
    renderHook(() => useDictation({ onError }));
    act(() => lastHookArgs.onError("Microphone permission denied"));
    expect(onError).toHaveBeenCalledWith("Microphone permission denied");
  });

  it("calls stop() once a cable disconnect persists past the debounce window", () => {
    jest.useFakeTimers();
    try {
      mockHookState.isListening = true;
      const { rerender } = renderHook(() => useDictation());
      expect(mockHookState.stop).not.toHaveBeenCalled();

      mockCableConnected = false;
      rerender();
      expect(mockHookState.stop).not.toHaveBeenCalled();

      act(() => jest.advanceTimersByTime(2500));
      expect(mockHookState.stop).toHaveBeenCalledTimes(1);
    } finally {
      jest.useRealTimers();
    }
  });

  it("does not stop when the cable reconnects before the debounce elapses", () => {
    jest.useFakeTimers();
    try {
      mockHookState.isListening = true;
      const { rerender } = renderHook(() => useDictation());

      mockCableConnected = false;
      rerender();
      act(() => jest.advanceTimersByTime(1000));

      mockCableConnected = true;
      rerender();
      act(() => jest.advanceTimersByTime(2500));

      expect(mockHookState.stop).not.toHaveBeenCalled();
    } finally {
      jest.useRealTimers();
    }
  });

  it("does not stop on mount just because cableConnected starts false", () => {
    mockCableConnected = false;
    renderHook(() => useDictation());
    expect(mockHookState.stop).not.toHaveBeenCalled();
  });

  it("debounce survives stop identity changes and calls the latest stop", () => {
    jest.useFakeTimers();
    try {
      mockHookState.isListening = true;
      const { rerender } = renderHook(() => useDictation());

      mockCableConnected = false;
      rerender();
      act(() => jest.advanceTimersByTime(1000));

      const newStop = jest.fn();
      mockHookState = { ...mockHookState, stop: newStop };
      rerender();
      act(() => jest.advanceTimersByTime(1500));

      expect(newStop).toHaveBeenCalledTimes(1);
    } finally {
      jest.useRealTimers();
    }
  });
});
