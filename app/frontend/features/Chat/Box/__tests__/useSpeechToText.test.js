import { act, renderHook } from "@testing-library/react";
import { useSpeechToText, resampleTo16k } from "../useSpeechToText";

jest.mock("../whisperTranscriber", () => ({
  transcribe: jest.fn(),
}));
import { transcribe } from "../whisperTranscriber";

function fireRAF() {
  const callbacks = window.__rafQueue || [];
  window.__rafQueue = [];
  callbacks.forEach((cb) => cb(performance.now()));
}

function makeFakeStream() {
  // A real MediaStream.getTracks() returns stable track references across
  // calls; returning a fresh mock array/track each call (as an earlier
  // version of this fixture did) makes "was this track's stop() called"
  // assertions unsatisfiable by any implementation, since the assertion
  // observes a different track object than the one the hook touched.
  const track = { stop: jest.fn() };
  return { getTracks: () => [track] };
}

function makeFakeAudioContext() {
  const processor = {
    connect: jest.fn(),
    disconnect: jest.fn(),
    onaudioprocess: null,
  };
  const analyser = {
    fftSize: 0,
    frequencyBinCount: 128,
    connect: jest.fn(),
    disconnect: jest.fn(),
    getByteTimeDomainData: jest.fn((arr) => arr.fill(128)), // silence baseline
  };
  const source = { connect: jest.fn() };
  return {
    sampleRate: 48000,
    destination: {},
    close: jest.fn(),
    createMediaStreamSource: jest.fn(() => source),
    createAnalyser: jest.fn(() => analyser),
    createScriptProcessor: jest.fn(() => processor),
    __processor: processor,
    __analyser: analyser,
  };
}

function pushAudioChunk(fakeAudioContext, value = 0.1, length = 4096) {
  fakeAudioContext.__processor.onaudioprocess({
    inputBuffer: { getChannelData: () => new Float32Array(length).fill(value) },
  });
}

describe("resampleTo16k", () => {
  it("returns the same array when already at 16kHz", () => {
    const input = new Float32Array([1, 2, 3]);
    expect(resampleTo16k(input, 16000)).toBe(input);
  });

  it("downsamples a 48kHz buffer to a third of the length", () => {
    const input = new Float32Array(48000).fill(0.5);
    const output = resampleTo16k(input, 48000);
    expect(output.length).toBe(16000);
  });
});

describe("useSpeechToText", () => {
  let fakeStream;
  let fakeAudioContext;
  const originalAudioContext = window.AudioContext;
  const originalGetUserMedia = navigator.mediaDevices?.getUserMedia;

  beforeEach(() => {
    jest.useFakeTimers();
    jest.setSystemTime(new Date("2026-04-20T10:00:00Z"));
    window.__rafQueue = [];
    window.requestAnimationFrame = jest.fn((cb) => {
      window.__rafQueue.push(cb);
      return window.__rafQueue.length;
    });
    window.cancelAnimationFrame = jest.fn();

    jest.clearAllMocks();
    fakeStream = makeFakeStream();
    fakeAudioContext = makeFakeAudioContext();
    window.AudioContext = jest.fn(() => fakeAudioContext);
    Object.defineProperty(navigator, "mediaDevices", {
      value: { getUserMedia: jest.fn().mockResolvedValue(fakeStream) },
      configurable: true,
    });
  });

  afterEach(() => {
    jest.useRealTimers();
    window.AudioContext = originalAudioContext;
    if (originalGetUserMedia) {
      Object.defineProperty(navigator, "mediaDevices", {
        value: { getUserMedia: originalGetUserMedia },
        configurable: true,
      });
    }
  });

  it("reports unsupported when getUserMedia is missing", () => {
    Object.defineProperty(navigator, "mediaDevices", {
      value: {},
      configurable: true,
    });
    const { result } = renderHook(() => useSpeechToText());
    expect(result.current.supported).toBe(false);
  });

  it("reports supported when getUserMedia and AudioContext exist", () => {
    const { result } = renderHook(() => useSpeechToText());
    expect(result.current.supported).toBe(true);
  });

  it("start() requests the microphone and enters listening state", async () => {
    const { result } = renderHook(() => useSpeechToText());
    await act(async () => {
      await result.current.start();
    });
    expect(navigator.mediaDevices.getUserMedia).toHaveBeenCalledWith({
      audio: true,
    });
    expect(result.current.isListening).toBe(true);
  });

  it("surfaces a permission-denied message and does not enter listening, when getUserMedia rejects with NotAllowedError", async () => {
    const onError = jest.fn();
    navigator.mediaDevices.getUserMedia.mockRejectedValue(
      Object.assign(new Error("denied"), { name: "NotAllowedError" }),
    );
    const { result } = renderHook(() => useSpeechToText({ onError }));
    await act(async () => {
      await result.current.start();
    });
    expect(onError).toHaveBeenCalledWith("Microphone permission denied");
    expect(result.current.isListening).toBe(false);
  });

  it("surfaces a no-microphone message when getUserMedia rejects with NotFoundError", async () => {
    const onError = jest.fn();
    navigator.mediaDevices.getUserMedia.mockRejectedValue(
      Object.assign(new Error("none"), { name: "NotFoundError" }),
    );
    const { result } = renderHook(() => useSpeechToText({ onError }));
    await act(async () => {
      await result.current.start();
    });
    expect(onError).toHaveBeenCalledWith("No microphone found");
  });

  it("re-transcribes accumulated samples on the periodic interval and reports interim text", async () => {
    const onTranscriptChange = jest.fn();
    transcribe.mockResolvedValue("hello world");
    const { result } = renderHook(() =>
      useSpeechToText({ onTranscriptChange }),
    );

    await act(async () => {
      await result.current.start();
    });
    pushAudioChunk(fakeAudioContext);

    await act(async () => {
      jest.advanceTimersByTime(1750);
      await Promise.resolve();
      await Promise.resolve();
    });

    expect(transcribe).toHaveBeenCalledTimes(1);
    expect(onTranscriptChange).toHaveBeenCalledWith("hello world", false);
  });

  it("skips a periodic tick if the previous transcription is still in flight", async () => {
    let resolveFirst;
    transcribe.mockImplementation(
      () =>
        new Promise((resolve) => {
          resolveFirst = resolve;
        }),
    );
    const { result } = renderHook(() => useSpeechToText());

    await act(async () => {
      await result.current.start();
    });
    pushAudioChunk(fakeAudioContext);

    await act(async () => {
      jest.advanceTimersByTime(1750); // tick 1 starts, still pending
      await Promise.resolve();
    });
    await act(async () => {
      jest.advanceTimersByTime(1750); // tick 2 — should be skipped, still in flight
      await Promise.resolve();
    });

    expect(transcribe).toHaveBeenCalledTimes(1);
    await act(async () => {
      resolveFirst("done");
      await Promise.resolve();
    });
  });

  it("stop() awaits any in-flight transcription, then runs one final pass and reports isFinal=true", async () => {
    const onTranscriptChange = jest.fn();
    let resolveTranscribe;
    transcribe.mockImplementation(
      () =>
        new Promise((resolve) => {
          resolveTranscribe = resolve;
        }),
    );
    const { result } = renderHook(() =>
      useSpeechToText({ onTranscriptChange }),
    );

    await act(async () => {
      await result.current.start();
    });
    pushAudioChunk(fakeAudioContext);
    await act(async () => {
      jest.advanceTimersByTime(1750); // kicks off the in-flight interim transcription
      await Promise.resolve();
    });

    let stopPromise;
    act(() => {
      stopPromise = result.current.stop();
    });
    expect(result.current.isFinalizing).toBe(true);
    expect(result.current.isListening).toBe(false);

    await act(async () => {
      resolveTranscribe("interim result"); // resolves the in-flight interim call
      await Promise.resolve();
      resolveTranscribe("final result"); // resolves stop()'s own final call
      await stopPromise;
    });

    expect(onTranscriptChange).toHaveBeenLastCalledWith("final result", true);
    expect(result.current.isFinalizing).toBe(false);
  });

  it("cancel() immediately stops listening and tears down without running a final transcription pass", async () => {
    transcribe.mockResolvedValue("partial");
    const onTranscriptChange = jest.fn();
    const { result } = renderHook(() => useSpeechToText({ onTranscriptChange }));

    await act(async () => {
      await result.current.start();
    });
    pushAudioChunk(fakeAudioContext);

    act(() => {
      result.current.cancel();
    });

    expect(result.current.isListening).toBe(false);
    expect(result.current.isFinalizing).toBe(false);
    expect(fakeAudioContext.close).toHaveBeenCalled();
    expect(fakeStream.getTracks()[0].stop).toHaveBeenCalled();
    // No interim tick has fired (no timer advanced), so transcribe() was
    // never called at all — cancel() must not trigger one either.
    expect(transcribe).not.toHaveBeenCalled();
  });

  it("cancel() suppresses a late-arriving interim transcription result", async () => {
    let resolveTranscribe;
    transcribe.mockImplementation(
      () => new Promise((resolve) => { resolveTranscribe = resolve; }),
    );
    const onTranscriptChange = jest.fn();
    const { result } = renderHook(() => useSpeechToText({ onTranscriptChange }));

    await act(async () => {
      await result.current.start();
    });
    pushAudioChunk(fakeAudioContext);

    await act(async () => {
      jest.advanceTimersByTime(1750); // kicks off an in-flight interim transcribe()
      await Promise.resolve();
    });
    expect(transcribe).toHaveBeenCalledTimes(1);

    act(() => {
      result.current.cancel();
    });

    await act(async () => {
      resolveTranscribe("late result"); // resolves after cancel
      await Promise.resolve();
    });

    expect(onTranscriptChange).not.toHaveBeenCalled();
  });

  it("a new start() after cancel() is not silently suppressed", async () => {
    transcribe.mockResolvedValue("hello");
    const onTranscriptChange = jest.fn();
    const { result } = renderHook(() => useSpeechToText({ onTranscriptChange }));

    await act(async () => {
      await result.current.start();
    });
    act(() => {
      result.current.cancel();
    });

    await act(async () => {
      await result.current.start();
    });
    pushAudioChunk(fakeAudioContext);
    await act(async () => {
      jest.advanceTimersByTime(1750);
      await Promise.resolve();
      await Promise.resolve();
    });

    expect(onTranscriptChange).toHaveBeenCalledWith("hello", false);
  });

  it("resets isFinalizing and tears down even when the final transcribe() call rejects", async () => {
    const onError = jest.fn();
    transcribe.mockRejectedValue(new Error("transcription failed"));
    const { result } = renderHook(() => useSpeechToText({ onError }));

    await act(async () => {
      await result.current.start();
    });
    pushAudioChunk(fakeAudioContext);

    let stopPromise;
    await act(async () => {
      stopPromise = result.current.stop();
      await stopPromise;
    });

    expect(onError).toHaveBeenCalledWith("Transcription failed");
    expect(result.current.isFinalizing).toBe(false);
    expect(fakeStream.getTracks()[0].stop).toHaveBeenCalled();
    expect(fakeAudioContext.close).toHaveBeenCalled();
  });

  it("amplitude follows analyser data via the rAF loop", async () => {
    fakeAudioContext.__analyser.getByteTimeDomainData = jest.fn((arr) =>
      arr.fill(200),
    );
    const { result } = renderHook(() => useSpeechToText());

    await act(async () => {
      await result.current.start();
    });
    act(() => {
      fireRAF();
    });

    expect(result.current.amplitude).toBeGreaterThan(0);
  });

  it("auto-stops after 2 seconds of silence once speech has been detected", async () => {
    const { result } = renderHook(() => useSpeechToText());
    await act(async () => {
      await result.current.start();
    });

    // A loud tick establishes that real speech happened.
    fakeAudioContext.__analyser.getByteTimeDomainData = jest.fn((arr) =>
      arr.fill(200),
    );
    act(() => {
      fireRAF();
    });
    expect(result.current.isListening).toBe(true);

    // Silence from here on.
    fakeAudioContext.__analyser.getByteTimeDomainData = jest.fn((arr) =>
      arr.fill(128),
    );
    act(() => {
      fireRAF(); // starts the silence countdown
    });

    await act(async () => {
      jest.advanceTimersByTime(2000);
      fireRAF(); // countdown has elapsed — should trigger stop()
      await Promise.resolve();
      await Promise.resolve();
    });

    expect(result.current.isListening).toBe(false);
    expect(result.current.isFinalizing).toBe(false);
  });

  it("does not auto-stop from silence if no speech has been detected yet", async () => {
    const { result } = renderHook(() => useSpeechToText());
    await act(async () => {
      await result.current.start();
    });

    // Silent from the very start — never crosses the speech threshold, so
    // the silence countdown must never begin.
    act(() => {
      fireRAF();
    });
    await act(async () => {
      jest.advanceTimersByTime(3000);
    });
    act(() => {
      fireRAF();
    });

    expect(result.current.isListening).toBe(true);
  });

  it("tears down the stream and audio context on unmount without throwing", async () => {
    const { result, unmount } = renderHook(() => useSpeechToText());
    await act(async () => {
      await result.current.start();
    });

    expect(() => unmount()).not.toThrow();
    expect(fakeStream.getTracks()[0].stop).toHaveBeenCalled();
    expect(fakeAudioContext.close).toHaveBeenCalled();
  });
});
