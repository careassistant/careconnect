# Mic Button / On-Device Speech-to-Text Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a mic button to the ChatBox composer that lets a user dictate text via fully on-device speech recognition (Whisper via `@huggingface/transformers`), with no audio leaving the browser.

**Architecture:** A thin `whisperTranscriber.js` wrapper lazily loads `Xenova/whisper-tiny.en` (self-hosted, mirroring the existing `classifier/embedder.js` pattern). A `useSpeechToText` hook owns mic capture (`getUserMedia`), live amplitude (`AnalyserNode`), and periodic re-transcription of the growing recording (~1.75s cadence) to approximate live captions. `MicButton` wires that hook into the Lexical editor (reusing `selectSuggestion`), sits between `ClearButton` and `SendButton` in the composer pill, and renders a real-amplitude-driven 4-bar waveform in place of the mic icon while listening.

**Tech Stack:** React, `@lexical/react` (existing), `@huggingface/transformers` (existing dependency, new usage), Jest + React Testing Library.

## Global Constraints

- English-only: `Xenova/whisper-tiny.en` (this app has no locale files besides `en.yml`/`devise.en.yml`).
- No CDN dependency at runtime — self-hosted via `public/models`/`public/ort`, extending the existing `bin/fetch-fe-model.mjs` provisioning pattern.
- Tap-to-start / tap-to-stop only — no hold gesture for the mic.
- Dictated text **appends** after the active line's existing text (never touches `committedLines` chips).
- No auto-submit after dictation — transcribed text always lands in the input for review.
- `Send` is disabled for the entire listening + finalizing span.
- `MicButton` renders `null` (not just disabled) when `getUserMedia`/`AudioContext` are unavailable.
- Waveform (4 bars replacing the mic icon while listening) is driven by real mic amplitude, not a fixed animation.
- Re-transcription cadence while listening: ~1.75s (`RETRANSCRIBE_INTERVAL_MS`).
- Error banner mirrors the existing `DisconnectedBanner` visual treatment, auto-dismissing after ~4s.

---

### Task 1: `whisperTranscriber.js` — Whisper pipeline wrapper

**Files:**
- Create: `app/frontend/features/Chat/Box/whisperTranscriber.js`

**Interfaces:**
- Produces: `warmUp(): Promise<transcriber|null>`, `isReady(): boolean`, `transcribe(audioFloat32Array: Float32Array): Promise<string>` — same shape as `classifier/embedder.js`'s `warmUp`/`isReady`/`embed`, so later tasks and tests can mock it identically (`jest.mock("../whisperTranscriber")`).

This file has **no dedicated unit test**, matching `classifier/embedder.js`'s own precedent (which also has no test file) — it's a thin pass-through to `@huggingface/transformers` whose correctness is verified by Task 2's manual pipeline smoke-check and by Task 3's tests (which mock this module entirely).

- [ ] **Step 1: Write the wrapper**

```javascript
// app/frontend/features/Chat/Box/whisperTranscriber.js

// Lazy in-browser Whisper transcriber (transformers.js) — mirrors
// classifier/embedder.js's warmUp/isReady/embed shape. The model (~40 MB
// quantized) is self-hosted (see bin/fetch-fe-model.mjs) and downloads once;
// the browser caches it after that. No audio or model data ever leaves the
// browser at runtime (env.allowRemoteModels = false below).

import { env, pipeline } from "@huggingface/transformers";

const MODEL_ID = "Xenova/whisper-tiny.en";

env.allowLocalModels = true;
env.localModelPath = "/models";
env.allowRemoteModels = false;
if (env.backends?.onnx?.wasm) env.backends.onnx.wasm.wasmPaths = "/ort/";

let transcriberPromise = null;
let ready = false;

// Kick off (or reuse) the model download. Safe to call eagerly on page load
// to warm the cache during idle time.
export function warmUp() {
  if (!transcriberPromise) {
    transcriberPromise = pipeline("automatic-speech-recognition", MODEL_ID, {
      dtype: "q8",
    })
      .then((transcriber) => {
        ready = true;
        return transcriber;
      })
      .catch((err) => {
        console.warn("[whisperTranscriber] model warm-up failed:", err);
        transcriberPromise = null;
        ready = false;
        return null;
      });
  }
  return transcriberPromise;
}

// True once the model has finished loading.
export function isReady() {
  return ready;
}

// audioFloat32Array must already be mono, 16kHz (see useSpeechToText's
// resampleTo16k). Throws if the model failed to load — callers surface
// that as an error banner rather than silently swallowing it.
export async function transcribe(audioFloat32Array) {
  const transcriber = await warmUp();
  if (!transcriber) throw new Error("Whisper model unavailable");
  const output = await transcriber(audioFloat32Array);
  return (output?.text || "").trim();
}
```

- [ ] **Step 2: Commit**

```bash
git add app/frontend/features/Chat/Box/whisperTranscriber.js
git commit -m "feat: add on-device Whisper transcriber wrapper"
```

---

### Task 2: Provision `Xenova/whisper-tiny.en` in `bin/fetch-fe-model.mjs`

**Files:**
- Modify: `bin/fetch-fe-model.mjs`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `public/models/Xenova/whisper-tiny.en/**` on disk (gitignored, same as the existing e5-small model directory) — `whisperTranscriber.js` (Task 1) reads from this path via `env.localModelPath = "/models"`.

Whisper's ONNX export has more files than the single-file e5-small embedding model (separate encoder/decoder graphs), and the exact filenames can vary slightly by export version. Rather than guessing a fixed file list (like `MODEL_FILES` does for e5-small), add a recursive-copy helper that copies whatever the pipeline actually cached.

- [ ] **Step 1: Add a recursive copy helper and a second model constant**

In `bin/fetch-fe-model.mjs`, change the import line to also pull in `readdirSync`:

```javascript
import { copyFileSync, existsSync, mkdirSync, readdirSync } from "node:fs";
```

Add these constants right after the existing `ORT_DEST` line:

```javascript
const WHISPER_MODEL_ID = "Xenova/whisper-tiny.en";
const WHISPER_MODEL_DEST = join(ROOT, "public/models", WHISPER_MODEL_ID);
```

Add this function after the existing `copyAll` function:

```javascript
// Whisper's encoder/decoder ONNX file set varies slightly by export
// version, so — unlike the curated MODEL_FILES list above — copy the
// entire cached model directory rather than guessing exact filenames.
function copyDirRecursive(srcDir, destDir) {
  if (!existsSync(srcDir)) return 0;
  let copied = 0;
  mkdirSync(destDir, { recursive: true });
  for (const entry of readdirSync(srcDir, { withFileTypes: true })) {
    const src = join(srcDir, entry.name);
    const dst = join(destDir, entry.name);
    if (entry.isDirectory()) {
      copied += copyDirRecursive(src, dst);
    } else {
      copyFileSync(src, dst);
      copied += 1;
    }
  }
  return copied;
}
```

- [ ] **Step 2: Provision the Whisper model in `main()`**

Change `main()` from:

```javascript
async function main() {
  // Populate the model cache if needed (no-op when cached). Uses the default
  // remote-allowed env at build time; the browser embedder is what runs offline.
  console.log(`Ensuring ${MODEL_ID} is cached…`);
  await pipeline("feature-extraction", MODEL_ID, { dtype: "q8" });

  copyAll(MODEL_FILES, join(env.cacheDir, MODEL_ID), MODEL_DEST, "model");
  copyAll(ORT_FILES, ortDistDir(), ORT_DEST, "ORT wasm");
}
```

to:

```javascript
async function main() {
  // Populate the model cache if needed (no-op when cached). Uses the default
  // remote-allowed env at build time; the browser embedder is what runs offline.
  console.log(`Ensuring ${MODEL_ID} is cached…`);
  await pipeline("feature-extraction", MODEL_ID, { dtype: "q8" });

  copyAll(MODEL_FILES, join(env.cacheDir, MODEL_ID), MODEL_DEST, "model");
  copyAll(ORT_FILES, ortDistDir(), ORT_DEST, "ORT wasm");

  console.log(`Ensuring ${WHISPER_MODEL_ID} is cached…`);
  await pipeline("automatic-speech-recognition", WHISPER_MODEL_ID, {
    dtype: "q8",
  });

  const whisperCopied = copyDirRecursive(
    join(env.cacheDir, WHISPER_MODEL_ID),
    WHISPER_MODEL_DEST,
  );
  console.log(
    `Copied ${whisperCopied} whisper model files into ${WHISPER_MODEL_DEST}`,
  );
}
```

- [ ] **Step 3: Run the script and verify provisioning**

```bash
node bin/fetch-fe-model.mjs
```

Expected: the existing e5-small logging, followed by `Ensuring Xenova/whisper-tiny.en is cached…` and `Copied N whisper model files into .../public/models/Xenova/whisper-tiny.en` with `N > 0`. This downloads the real model (~40 MB) on first run.

```bash
find public/models/Xenova/whisper-tiny.en -type f
```

Expected: at least a `config.json`, a `tokenizer.json`/`tokenizer_config.json`, and one or more `.onnx` files under an `onnx/` subdirectory.

- [ ] **Step 4: Smoke-test the pipeline directly (no new dependency, no real audio needed)**

```bash
node --input-type=module -e "
import { pipeline } from '@huggingface/transformers';
const transcriber = await pipeline('automatic-speech-recognition', 'Xenova/whisper-tiny.en', { dtype: 'q8' });
const silence = new Float32Array(16000); // 1s of silence at 16kHz
const output = await transcriber(silence);
console.log('SMOKE_TEST_OK', JSON.stringify(output));
"
```

Expected: prints `SMOKE_TEST_OK` followed by a JSON object with a `text` key (likely empty or near-empty for silence) and **no thrown error** — this confirms the `dtype: "q8"` quantization actually loads and runs inference for this model, which is the real risk this step is checking for, not transcription accuracy.

- [ ] **Step 5: Commit**

```bash
git add bin/fetch-fe-model.mjs
git commit -m "feat: provision Xenova/whisper-tiny.en alongside the existing e5-small model"
```

---

### Task 3: `useSpeechToText` hook — mic capture, amplitude, periodic re-transcription

**Files:**
- Create: `app/frontend/features/Chat/Box/useSpeechToText.js`
- Test: `app/frontend/features/Chat/Box/__tests__/useSpeechToText.test.js`

**Interfaces:**
- Consumes: `transcribe` from `./whisperTranscriber` (Task 1).
- Produces: `useSpeechToText({ onTranscriptChange(text: string, isFinal: boolean), onError(message: string) }): { supported: boolean, isListening: boolean, isFinalizing: boolean, amplitude: number (0..1), start(): Promise<void>, stop(): Promise<void> }` — `MicButton` (Task 4) consumes this exact shape.
- Also exports `resampleTo16k(float32Array, sourceSampleRate): Float32Array` for direct unit testing.

- [ ] **Step 1: Write the failing tests**

```javascript
// app/frontend/features/Chat/Box/__tests__/useSpeechToText.test.js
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
  // calls; returning a fresh mock array/track each call makes "was this
  // track's stop() called" assertions unsatisfiable by any implementation.
  const track = { stop: jest.fn() };
  return { getTracks: () => [track] };
}

function makeFakeAudioContext() {
  const processor = { connect: jest.fn(), disconnect: jest.fn(), onaudioprocess: null };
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
    Object.defineProperty(navigator, "mediaDevices", { value: {}, configurable: true });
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
    expect(navigator.mediaDevices.getUserMedia).toHaveBeenCalledWith({ audio: true });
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
    const { result } = renderHook(() => useSpeechToText({ onTranscriptChange }));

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
      () => new Promise((resolve) => { resolveFirst = resolve; }),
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
      () => new Promise((resolve) => { resolveTranscribe = resolve; }),
    );
    const { result } = renderHook(() => useSpeechToText({ onTranscriptChange }));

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

  it("amplitude follows analyser data via the rAF loop", async () => {
    fakeAudioContext.__analyser.getByteTimeDomainData = jest.fn((arr) => arr.fill(200));
    const { result } = renderHook(() => useSpeechToText());

    await act(async () => {
      await result.current.start();
    });
    act(() => {
      fireRAF();
    });

    expect(result.current.amplitude).toBeGreaterThan(0);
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/useSpeechToText.test.js`
Expected: FAIL — `Cannot find module '../useSpeechToText'`.

- [ ] **Step 3: Write the hook**

```javascript
// app/frontend/features/Chat/Box/useSpeechToText.js
import { useCallback, useEffect, useRef, useState } from "react";
import { transcribe } from "./whisperTranscriber";

const TARGET_SAMPLE_RATE = 16000;
const RETRANSCRIBE_INTERVAL_MS = 1750;

// Simple linear-interpolation resampler — good enough for short spoken
// dictation and avoids pulling in a heavier resampling dependency.
export function resampleTo16k(float32Array, sourceSampleRate) {
  if (sourceSampleRate === TARGET_SAMPLE_RATE) return float32Array;
  const ratio = sourceSampleRate / TARGET_SAMPLE_RATE;
  const newLength = Math.round(float32Array.length / ratio);
  const result = new Float32Array(newLength);
  for (let i = 0; i < newLength; i++) {
    const srcIndex = i * ratio;
    const i0 = Math.floor(srcIndex);
    const i1 = Math.min(i0 + 1, float32Array.length - 1);
    const frac = srcIndex - i0;
    result[i] = float32Array[i0] * (1 - frac) + float32Array[i1] * frac;
  }
  return result;
}

export function useSpeechToText({
  onTranscriptChange = () => {},
  onError = () => {},
} = {}) {
  const [isListening, setIsListening] = useState(false);
  const [isFinalizing, setIsFinalizing] = useState(false);
  const [amplitude, setAmplitude] = useState(0);

  const streamRef = useRef(null);
  const audioContextRef = useRef(null);
  const analyserRef = useRef(null);
  const processorRef = useRef(null);
  const samplesRef = useRef([]);
  const rafRef = useRef(null);
  const intervalRef = useRef(null);
  const inFlightRef = useRef(null);

  const supported =
    typeof navigator !== "undefined" &&
    !!navigator.mediaDevices?.getUserMedia &&
    typeof (window.AudioContext || window.webkitAudioContext) === "function";

  const teardown = useCallback(() => {
    if (rafRef.current != null) cancelAnimationFrame(rafRef.current);
    rafRef.current = null;
    if (intervalRef.current != null) clearInterval(intervalRef.current);
    intervalRef.current = null;
    processorRef.current?.disconnect();
    processorRef.current = null;
    analyserRef.current?.disconnect();
    analyserRef.current = null;
    audioContextRef.current?.close();
    audioContextRef.current = null;
    streamRef.current?.getTracks().forEach((track) => track.stop());
    streamRef.current = null;
    samplesRef.current = [];
    setAmplitude(0);
  }, []);

  const concatenateSamples = useCallback(() => {
    const total = samplesRef.current.reduce((n, chunk) => n + chunk.length, 0);
    const merged = new Float32Array(total);
    let offset = 0;
    for (const chunk of samplesRef.current) {
      merged.set(chunk, offset);
      offset += chunk.length;
    }
    return merged;
  }, []);

  // [Amended during implementation] The original draft made runTranscription
  // an `async function` awaited via `.finally()`. That adds an extra
  // microtask-queue hop before stop()'s `await inFlightRef.current`
  // continuation resumes — enough that, under fake-timer test interleaving,
  // stop()'s own final-pass transcribe() call landed a turn too late and the
  // "stop() awaits in-flight, then final pass" test hung. Returning the raw
  // transcribe() promise (with side effects attached via a detached
  // `.then()` nothing awaits) makes stop()'s await resolve in the same
  // microtask wave as the interim handler, so it can chain its final pass
  // immediately. Described behavior is unchanged — only the promise
  // plumbing needed to actually deliver it under real interleaving.
  const runTranscription = useCallback(
    (isFinal) => {
      const native = concatenateSamples();
      if (native.length === 0) return Promise.resolve();
      const resampled = resampleTo16k(native, audioContextRef.current.sampleRate);
      const promise = transcribe(resampled);
      promise.then(
        (text) => onTranscriptChange(text, isFinal),
        () => onError("Transcription failed"),
      );
      return promise;
    },
    [concatenateSamples, onTranscriptChange, onError],
  );

  const scheduleInterim = useCallback(() => {
    if (inFlightRef.current) return; // previous interim pass still running
    const promise = runTranscription(false);
    inFlightRef.current = promise;
    promise.finally(() => {
      if (inFlightRef.current === promise) inFlightRef.current = null;
    });
  }, [runTranscription]);

  const sampleAmplitude = useCallback(() => {
    if (!analyserRef.current) return;
    const data = new Uint8Array(analyserRef.current.frequencyBinCount);
    analyserRef.current.getByteTimeDomainData(data);
    let sumSquares = 0;
    for (let i = 0; i < data.length; i++) {
      const v = (data[i] - 128) / 128;
      sumSquares += v * v;
    }
    const rms = Math.sqrt(sumSquares / data.length);
    setAmplitude(Math.min(1, rms * 4));
    rafRef.current = requestAnimationFrame(sampleAmplitude);
  }, []);

  const start = useCallback(async () => {
    if (!supported || isListening) return;
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      streamRef.current = stream;

      const AudioContextCtor = window.AudioContext || window.webkitAudioContext;
      const audioContext = new AudioContextCtor();
      audioContextRef.current = audioContext;

      const source = audioContext.createMediaStreamSource(stream);

      const analyser = audioContext.createAnalyser();
      analyser.fftSize = 256;
      analyserRef.current = analyser;
      source.connect(analyser);

      const processor = audioContext.createScriptProcessor(4096, 1, 1);
      processorRef.current = processor;
      samplesRef.current = [];
      processor.onaudioprocess = (event) => {
        samplesRef.current.push(new Float32Array(event.inputBuffer.getChannelData(0)));
      };
      source.connect(processor);
      processor.connect(audioContext.destination);

      setIsListening(true);
      rafRef.current = requestAnimationFrame(sampleAmplitude);
      intervalRef.current = setInterval(scheduleInterim, RETRANSCRIBE_INTERVAL_MS);
    } catch (err) {
      onError(
        err?.name === "NotAllowedError" ? "Microphone permission denied"
          : err?.name === "NotFoundError" ? "No microphone found"
          : "Could not access microphone",
      );
      teardown();
    }
  }, [supported, isListening, sampleAmplitude, scheduleInterim, onError, teardown]);

  const stop = useCallback(async () => {
    if (!isListening) return;
    if (intervalRef.current != null) clearInterval(intervalRef.current);
    intervalRef.current = null;
    setIsListening(false);
    setIsFinalizing(true);
    if (inFlightRef.current) await inFlightRef.current;
    await runTranscription(true);
    setIsFinalizing(false);
    teardown();
  }, [isListening, runTranscription, teardown]);

  useEffect(() => teardown, [teardown]);

  return { supported, isListening, isFinalizing, amplitude, start, stop };
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/useSpeechToText.test.js`
Expected: PASS, all tests green.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/useSpeechToText.js app/frontend/features/Chat/Box/__tests__/useSpeechToText.test.js
git commit -m "feat: add useSpeechToText hook for mic capture and periodic re-transcription"
```

---

### Task 4: `MicButton` component

**Files:**
- Create: `app/frontend/features/Chat/Box/MicButton.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`

**Interfaces:**
- Consumes: `useSpeechToText` (Task 3), `selectSuggestion` from `./suggestionUtils` (existing), `useCareApp` from `@/features/Chat/CareAppContext` (existing, for `cableConnected`).
- Produces: `MicButton({ onListeningChange = () => {}, onError = () => {} })` — a `<button>` (or `null` if unsupported). `onListeningChange(isListeningOrFinalizing: boolean)` fires whenever the combined listening/finalizing state changes; `onError(message: string)` bubbles up `useSpeechToText`'s error messages. Consumed by `Pill`/`ChatBox` in Task 7.

- [ ] **Step 1: Write the failing tests**

```jsx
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
    };
  });

  it("renders null when speech-to-text is unsupported", () => {
    mockHookState.supported = false;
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

  it("passes onError through to the parent", () => {
    const onError = jest.fn();
    renderMic({ onError });
    act(() => {
      lastHookArgs.onError("Microphone permission denied");
    });
    expect(onError).toHaveBeenCalledWith("Microphone permission denied");
  });
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`
Expected: FAIL — `Cannot find module '../MicButton'`.

- [ ] **Step 3: Write the component**

```jsx
// app/frontend/features/Chat/Box/MicButton.jsx
import { useCallback, useEffect, useRef } from "react";
import { $getRoot } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { selectSuggestion } from "./suggestionUtils";
import { useSpeechToText } from "./useSpeechToText";
import { useCareApp } from "@/features/Chat/CareAppContext";

// Relative height multipliers for the 4 waveform bars — gives visual
// variety from a single amplitude signal instead of 4 bars moving in lockstep.
const BAR_COEFFICIENTS = [0.5, 1, 0.75, 1.15];

export function MicButton({ onListeningChange = () => {}, onError = () => {} }) {
  const [editor] = useLexicalComposerContext();
  const { cableConnected } = useCareApp();
  const baseTextRef = useRef("");

  const handleTranscriptChange = useCallback(
    (transcript) => {
      const base = baseTextRef.current;
      const combined = base && transcript ? `${base} ${transcript}` : base || transcript;
      selectSuggestion(editor, combined);
    },
    [editor],
  );

  const { supported, isListening, isFinalizing, amplitude, start, stop } =
    useSpeechToText({ onTranscriptChange: handleTranscriptChange, onError });

  useEffect(() => {
    onListeningChange(isListening || isFinalizing);
  }, [isListening, isFinalizing, onListeningChange]);

  const handleClick = useCallback(() => {
    if (isListening) {
      stop();
      return;
    }
    editor.getEditorState().read(() => {
      baseTextRef.current = $getRoot().getTextContent().trim();
    });
    start();
  }, [editor, isListening, start, stop]);

  if (!supported) return null;

  const disabled = !cableConnected || isFinalizing;

  return (
    <button
      type="button"
      aria-label={isListening ? "Stop dictation" : "Start dictation"}
      title={isListening ? "Tap to stop" : "Tap to speak"}
      disabled={disabled}
      onClick={handleClick}
      className={`flex shrink-0 items-center justify-center rounded-full transition size-11 ${isListening ? "bg-[var(--cc-danger)] text-white" : ""}`}
    >
      {isListening ? (
        <span className="flex h-4 items-center justify-center gap-0.5" data-testid="mic-waveform">
          {BAR_COEFFICIENTS.map((coef, i) => (
            <span
              key={i}
              className="w-0.5 rounded-full bg-current"
              style={{ height: `${4 + amplitude * 12 * coef}px` }}
            />
          ))}
        </span>
      ) : (
        <svg viewBox="0 0 20 20" fill="currentColor" className="size-4">
          <path d="M10 2a3 3 0 00-3 3v5a3 3 0 006 0V5a3 3 0 00-3-3z" />
          <path d="M5.5 9a.5.5 0 00-1 0 5.5 5.5 0 004.75 5.45v1.55H7a.5.5 0 000 1h6a.5.5 0 000-1h-2.25v-1.55A5.5 5.5 0 0016.5 9a.5.5 0 00-1 0 4.5 4.5 0 01-9 0z" />
        </svg>
      )}
    </button>
  );
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`
Expected: PASS, all tests green.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/MicButton.jsx app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx
git commit -m "feat: add MicButton with real-amplitude waveform"
```

---

### Task 5: `MicErrorBanner` component

**Files:**
- Create: `app/frontend/features/Chat/Box/MicErrorBanner.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/MicErrorBanner.test.jsx`

**Interfaces:**
- Produces: `MicErrorBanner({ message: string|null, onDismiss = () => {} })` — renders `null` when `message` is falsy; auto-calls `onDismiss()` after 4000ms. Consumed by `ChatBox` in Task 7.

- [ ] **Step 1: Write the failing tests**

```jsx
// app/frontend/features/Chat/Box/__tests__/MicErrorBanner.test.jsx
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/MicErrorBanner.test.jsx`
Expected: FAIL — `Cannot find module '../MicErrorBanner'`.

- [ ] **Step 3: Write the component**

```jsx
// app/frontend/features/Chat/Box/MicErrorBanner.jsx
import { useEffect } from "react";

const AUTO_DISMISS_MS = 4000;

export function MicErrorBanner({ message, onDismiss = () => {} }) {
  useEffect(() => {
    if (!message) return;
    const id = setTimeout(onDismiss, AUTO_DISMISS_MS);
    return () => clearTimeout(id);
  }, [message, onDismiss]);

  if (!message) return null;

  return (
    <div className="mx-4 mb-1 flex items-center gap-2 rounded-lg bg-red-50 px-3 py-2 text-sm text-red-600 dark:bg-red-950 dark:text-red-400">
      <span aria-hidden="true">⚠</span>
      {message}
    </div>
  );
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/MicErrorBanner.test.jsx`
Expected: PASS, all tests green.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/MicErrorBanner.jsx app/frontend/features/Chat/Box/__tests__/MicErrorBanner.test.jsx
git commit -m "feat: add MicErrorBanner for mic/transcription errors"
```

---

### Task 6: `SendButton` — disable while listening

**Files:**
- Modify: `app/frontend/features/Chat/Box/SendButton.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`

**Interfaces:**
- Consumes: nothing new.
- Produces: `SendButton` now accepts an additional `isListening = false` prop. Consumed by `Pill` in Task 7.

- [ ] **Step 1: Write the failing tests**

Add this `describe` block to the end of `app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`, just before the file's closing `});`:

```jsx
  describe("disabled while listening", () => {
    it("is disabled when isListening is true, even with text and a connected cable", () => {
      seedText("hello");
      renderSend({ isListening: true });
      flushUpdateListeners();
      expect(screen.getByRole("button")).toBeDisabled();
    });

    it("is enabled when isListening is false, with text and a connected cable", () => {
      seedText("hello");
      renderSend({ isListening: false });
      flushUpdateListeners();
      expect(screen.getByRole("button")).not.toBeDisabled();
    });
  });
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`
Expected: FAIL — the new "is disabled when isListening is true" test fails because `SendButton` does not yet accept/use an `isListening` prop.

- [ ] **Step 3: Update `SendButton`**

In `app/frontend/features/Chat/Box/SendButton.jsx`, change the function signature from:

```javascript
export function SendButton({
  onSubmit = () => {},
  isTouch,
  committedLines = [],
  onSubmitted = () => {},
}) {
```

to:

```javascript
export function SendButton({
  onSubmit = () => {},
  isTouch,
  committedLines = [],
  onSubmitted = () => {},
  isListening = false,
}) {
```

Change the `useHoldGesture` call's `disabled` line from:

```javascript
    disabled: !hasText || !cableConnected || (active !== "idle" && active !== "submit"),
```

to:

```javascript
    disabled: !hasText || !cableConnected || isListening || (active !== "idle" && active !== "submit"),
```

Change the render-time `disabled` line from:

```javascript
  const disabled = !hasText || !cableConnected;
```

to:

```javascript
  const disabled = !hasText || !cableConnected || isListening;
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`
Expected: PASS, all tests green (existing tests unaffected — `isListening` defaults to `false`).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/SendButton.jsx app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx
git commit -m "feat: disable SendButton while mic dictation is listening or finalizing"
```

---

### Task 7: Wire `MicButton`/`MicErrorBanner` into `ChatBox`

**Files:**
- Modify: `app/frontend/features/Chat/Box/index.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/index.test.jsx`

**Interfaces:**
- Consumes: `MicButton` (Task 4), `MicErrorBanner` (Task 5), `SendButton`'s new `isListening` prop (Task 6).
- Produces: `Pill` renders `MicButton` between `ClearButton` and `SendButton`; `ChatBox` owns `isListening`/`micError` state and renders `MicErrorBanner` alongside `DisconnectedBanner`; the pill's border reflects `isListening` the same way it reflects `active === "clear"`.

- [ ] **Step 1: Write the failing tests**

Add this `describe` block to `app/frontend/features/Chat/Box/__tests__/index.test.jsx` (near the other top-level `describe` blocks — the file already imports `render`, `screen`, `act`, and the shared Lexical mocks, so no new imports are needed):

First, add this to `index.test.jsx`'s existing top-level `beforeEach` (the file already has one from earlier tasks) so `MicButton` reports `supported: true` and can actually complete a `start()` call — jsdom does not implement `getUserMedia`/`AudioContext` by default:

```javascript
  beforeEach(() => {
    // ... existing beforeEach body ...
    Object.defineProperty(navigator, "mediaDevices", {
      value: {
        getUserMedia: jest.fn().mockResolvedValue({ getTracks: () => [{ stop: jest.fn() }] }),
      },
      configurable: true,
    });
    window.AudioContext = jest.fn(() => ({
      sampleRate: 48000,
      destination: {},
      close: jest.fn(),
      createMediaStreamSource: jest.fn(() => ({ connect: jest.fn() })),
      createAnalyser: jest.fn(() => ({
        fftSize: 0,
        frequencyBinCount: 128,
        connect: jest.fn(),
        disconnect: jest.fn(),
        getByteTimeDomainData: jest.fn(),
      })),
      createScriptProcessor: jest.fn(() => ({ connect: jest.fn(), disconnect: jest.fn() })),
    }));
  });
```

Then add this `describe` block (uses the real `useSpeechToText` hook end-to-end, exercised through the stubs above rather than mocked — this is the one place in the suite that proves the whole chain wires together):

```jsx
describe("mic dictation wiring", () => {
  it("renders the mic button in the pill", () => {
    renderChatBox();
    expect(screen.getByRole("button", { name: /start dictation/i })).toBeInTheDocument();
  });

  it("disables Send while the mic reports listening", async () => {
    renderChatBox();
    // [Amended during implementation] cableConnected starts false in this
    // file's default render. Without simulateConnected() here, the mic
    // button itself would be disabled (its click would do nothing) and
    // Send would already be disabled by !cableConnected regardless of
    // isListening — the assertion below would pass for the wrong reason.
    simulateConnected();
    const { $getRoot } = require("lexical");
    $getRoot.mockReturnValue({
      getTextContent: jest.fn(() => "hello"),
      clear: jest.fn(),
      append: jest.fn(),
    });
    mockEditor.updateListeners.forEach((l) => {
      act(() => {
        l({ editorState: { read: (fn) => fn() } });
      });
    });

    await act(async () => {
      screen.getByRole("button", { name: /start dictation/i }).click();
      await Promise.resolve();
      await Promise.resolve();
    });

    expect(screen.getByRole("button", { name: "Send" })).toBeDisabled();
  });
});
```

(This relies on `renderChatBox()` already defined at the top of `index.test.jsx` from earlier tasks in this file's history.)

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/index.test.jsx`
Expected: FAIL — no button with accessible name `/start dictation/i` exists yet.

- [ ] **Step 3: Wire `MicButton` and `MicErrorBanner` into `ChatBox`**

In `app/frontend/features/Chat/Box/index.jsx`, add imports:

```javascript
import { MicButton } from "./MicButton";
import { MicErrorBanner } from "./MicErrorBanner";
```

Change the `Pill` function signature from:

```javascript
function Pill({
  focusRef,
  placeholderRef,
  onSubmit,
  minHeight,
  isTouch,
  committedLines,
  onCommitLine,
  onRemoveLine,
  onResetLines,
}) {
  const { active } = useHoldState();
  const { cableConnected } = useCareApp();

  return (
    <div
      className={clsx(
        "relative flex items-center gap-2 rounded-2xl px-4 py-2",
        !cableConnected ? "animate-spin-border-red-shimmering"
        : active === "submit" ? "animate-spin-border-success"
        : active === "clear" ? "animate-spin-border-red"
        : "cc-input-pill",
      )}
      onClick={() => focusRef.current?.()}
    >
```

to:

```javascript
function Pill({
  focusRef,
  placeholderRef,
  onSubmit,
  minHeight,
  isTouch,
  committedLines,
  onCommitLine,
  onRemoveLine,
  onResetLines,
  isListening,
  onListeningChange,
  onMicError,
}) {
  const { active } = useHoldState();
  const { cableConnected } = useCareApp();

  return (
    <div
      className={clsx(
        "relative flex items-center gap-2 rounded-2xl px-4 py-2",
        !cableConnected ? "animate-spin-border-red-shimmering"
        : isListening ? "animate-spin-border-red"
        : active === "submit" ? "animate-spin-border-success"
        : active === "clear" ? "animate-spin-border-red"
        : "cc-input-pill",
      )}
      onClick={() => focusRef.current?.()}
    >
```

Change the button row from:

```jsx
      <ClearButton
        isTouch={isTouch}
        committedLines={committedLines}
        onClearLines={onResetLines}
      />
      <SendButton
        onSubmit={onSubmit}
        isTouch={isTouch}
        committedLines={committedLines}
        onSubmitted={onResetLines}
      />
    </div>
  );
}
```

to:

```jsx
      <ClearButton
        isTouch={isTouch}
        committedLines={committedLines}
        onClearLines={onResetLines}
      />
      <MicButton onListeningChange={onListeningChange} onError={onMicError} />
      <SendButton
        onSubmit={onSubmit}
        isTouch={isTouch}
        committedLines={committedLines}
        onSubmitted={onResetLines}
        isListening={isListening}
      />
    </div>
  );
}
```

Change `ChatBox` from:

```javascript
export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null);
  const placeholderRef = useRef(null);
  const isTouch = useTouchDevice();
  const { cableConnected } = useCareApp();

  const [committedLines, setCommittedLines] = useState([]);
```

to:

```javascript
export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null);
  const placeholderRef = useRef(null);
  const isTouch = useTouchDevice();
  const { cableConnected } = useCareApp();

  // MicButton calls onListeningChange(isListening || isFinalizing) — this
  // stays true through the brief finalizing pass too, so Send and the pill
  // border stay in the "mic active" treatment for the whole span, not just
  // the listening portion.
  const [isListening, setIsListening] = useState(false);
  const [micError, setMicError] = useState(null);

  const [committedLines, setCommittedLines] = useState([]);
```

and the JSX return from:

```jsx
      <LexicalComposer initialConfig={initialConfig}>
        <HoldStateProvider>
          {!cableConnected && <DisconnectedBanner />}
          <div className="relative mb-45">
            <Pill
              focusRef={focusRef}
              placeholderRef={placeholderRef}
              onSubmit={handleSubmit}
              minHeight={minHeight}
              isTouch={isTouch}
              committedLines={committedLines}
              onCommitLine={commitLine}
              onRemoveLine={removeLine}
              onResetLines={resetLines}
            />
            <SuggestionCards
              isTouch={isTouch}
              committedLines={committedLines}
            />
          </div>
        </HoldStateProvider>
      </LexicalComposer>
```

to:

```jsx
      <LexicalComposer initialConfig={initialConfig}>
        <HoldStateProvider>
          {!cableConnected && <DisconnectedBanner />}
          <MicErrorBanner message={micError} onDismiss={() => setMicError(null)} />
          <div className="relative mb-45">
            <Pill
              focusRef={focusRef}
              placeholderRef={placeholderRef}
              onSubmit={handleSubmit}
              minHeight={minHeight}
              isTouch={isTouch}
              committedLines={committedLines}
              onCommitLine={commitLine}
              onRemoveLine={removeLine}
              onResetLines={resetLines}
              isListening={isListening}
              onListeningChange={setIsListening}
              onMicError={setMicError}
            />
            <SuggestionCards
              isTouch={isTouch}
              committedLines={committedLines}
            />
          </div>
        </HoldStateProvider>
      </LexicalComposer>
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/index.test.jsx`
Expected: PASS, all tests green (including all pre-existing tests in this file — no regressions).

Then run the full Box suite:

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box`
Expected: PASS, all suites green.

- [ ] **Step 5: Run rubocop-equivalent lint check**

```bash
npx eslint app/frontend/features/Chat/Box/index.jsx app/frontend/features/Chat/Box/__tests__/index.test.jsx
```

Fix any newly introduced offenses (compare against `git diff` to confirm you're only fixing lines you touched).

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/Box/index.jsx app/frontend/features/Chat/Box/__tests__/index.test.jsx
git commit -m "feat: wire MicButton and MicErrorBanner into the ChatBox pill"
```

---

### Task 8: Warm up the Whisper model on `Chat` mount

**Files:**
- Modify: `app/frontend/features/Chat/index.jsx`
- Test: `app/frontend/features/Chat/__tests__/index.test.jsx`

**Interfaces:**
- Consumes: `warmUp` from `./Box/whisperTranscriber` (Task 1).
- Produces: nothing new for later tasks — this is the final integration point.

- [ ] **Step 1: Write the failing test**

In `app/frontend/features/Chat/__tests__/index.test.jsx`, add a mock for the new module right after the existing `jest.mock("../classifier", ...)` block near the top of the file:

```javascript
jest.mock("../Box/whisperTranscriber", () => ({
  warmUp: jest.fn(),
}));
```

Then add this test (near other mount-behavior tests in the file):

```jsx
it("warms up the Whisper model on mount", () => {
  const { warmUp } = require("../Box/whisperTranscriber");
  renderChat();
  expect(warmUp).toHaveBeenCalled();
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/__tests__/index.test.jsx`
Expected: FAIL — `warmUp` from `../Box/whisperTranscriber` has not been called.

- [ ] **Step 3: Call `warmUp` on mount**

In `app/frontend/features/Chat/index.jsx`, change the import line from:

```javascript
import { classifyTurn, warmUp } from "./classifier";
```

to:

```javascript
import { classifyTurn, warmUp } from "./classifier";
import { warmUp as warmUpWhisper } from "./Box/whisperTranscriber";
```

and change the warm-up effect from:

```javascript
  // Warm the in-browser classifier in the background so later turns can be
  // predicted locally; turns sent before it is ready fall back to the server.
  useEffect(() => {
    warmUp();
  }, []);
```

to:

```javascript
  // Warm the in-browser classifier and the Whisper mic-dictation model in
  // the background so both are ready before they're first needed; turns
  // sent before the classifier is warm fall back to the server, and a mic
  // tap before Whisper is warm just waits on the in-flight promise.
  useEffect(() => {
    warmUp();
    warmUpWhisper();
  }, []);
```

- [ ] **Step 4: Run test to verify it passes**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/__tests__/index.test.jsx`
Expected: PASS, all tests green.

- [ ] **Step 5: Run the full frontend test suite**

```bash
npx jest --config jest/jest.config.cjs
```

Expected: PASS, no regressions anywhere in the suite.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/index.jsx app/frontend/features/Chat/__tests__/index.test.jsx
git commit -m "feat: warm up the Whisper model alongside the classifier on Chat mount"
```

---

## Manual Verification (after all tasks)

Automated tests mock every browser API involved (`getUserMedia`, `AudioContext`, `whisperTranscriber`), so a real end-to-end check in an actual browser is the only way to confirm the full pipeline — mic permission prompt, real waveform reactivity, real Whisper transcription quality, and timing feel of the ~1.75s interim cadence:

1. `bin/dev` to start the dev server.
2. Open the chat page in Chrome, click the mic button, grant microphone permission when prompted.
3. Say a short sentence — confirm the waveform bars react to your voice and interim text appears within ~2 seconds, updating as you keep talking.
4. Tap the mic again — confirm a brief busy state, then the finalized transcript replaces the interim text and `Send` becomes clickable again.
5. Deny the permission prompt (or test in a private/incognito context that blocks it) — confirm the error banner appears with "Microphone permission denied" and auto-dismisses after ~4 seconds.
6. Type some text, then tap the mic and dictate more — confirm the dictated text is appended after the typed text with a single space.

---

### Task 10: Hold-to-clear cancels an active recording

**Not part of the original 8-task plan.** The design spec (§2, "Text insertion behavior") promised that completing hold-to-clear during listening both clears the text and cancels the recording session, but no task ever implemented the `ClearButton`↔mic wiring — found by the final whole-feature review. This task closes that gap.

**Files:**
- Modify: `app/frontend/features/Chat/Box/useSpeechToText.js`
- Modify: `app/frontend/features/Chat/Box/MicButton.jsx`
- Modify: `app/frontend/features/Chat/Box/ClearButton.jsx`
- Modify: `app/frontend/features/Chat/Box/index.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/useSpeechToText.test.js`
- Test: `app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/index.test.jsx`

**Interfaces:**
- Consumes: nothing new from other pending tasks.
- Produces: `useSpeechToText` gains a `cancel(): void` function in its returned object (alongside the existing `start`/`stop`). `MicButton` gains an `onCancelReady(cancelFn: () => void) => void` prop, called whenever its `cancel` reference changes (effectively once, on mount). `ClearButton` gains an `onCancelRecording: () => void` prop, called from its existing hold-completion handler.

Unlike `stop()` (graceful — awaits any in-flight transcription, then runs one final pass so dictated words remain in the input), `cancel()` is abrupt: it tears down the mic immediately and discards any in-flight or subsequent transcription result, since the whole point is the text is being wiped and must not be silently repopulated by a transcription that resolves moments later.

- [ ] **Step 1: Write the failing tests for `cancel()`**

Add these three tests to `app/frontend/features/Chat/Box/__tests__/useSpeechToText.test.js`, in the existing `describe("useSpeechToText", ...)` block (after the existing `"stop() awaits any in-flight transcription..."` test):

```javascript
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/useSpeechToText.test.js`
Expected: FAIL — `result.current.cancel is not a function`.

- [ ] **Step 3: Add `cancel()` to the hook**

In `app/frontend/features/Chat/Box/useSpeechToText.js`, add a new ref alongside the existing ones:

```javascript
  const inFlightRef = useRef(null);
  const cancelledRef = useRef(false);
```

Change `runTranscription`'s `.then()` call from:

```javascript
      promise.then(
        (text) => onTranscriptChange(text, isFinal),
        () => onError("Transcription failed"),
      );
```

to:

```javascript
      promise.then(
        (text) => {
          if (!cancelledRef.current) onTranscriptChange(text, isFinal);
        },
        () => {
          if (!cancelledRef.current) onError("Transcription failed");
        },
      );
```

Change `start()`'s opening guard line from:

```javascript
  const start = useCallback(async () => {
    if (!supported || isListening) return;
    try {
```

to:

```javascript
  const start = useCallback(async () => {
    if (!supported || isListening) return;
    cancelledRef.current = false;
    try {
```

Add a new `cancel` callback right after `stop`:

```javascript
  // Abrupt cancel — unlike stop(), does not wait for or run a final
  // transcription pass; used when the caller (ClearButton's hold-to-clear)
  // wants the mic released immediately without writing any more
  // transcribed text into an editor that's being cleared.
  const cancel = useCallback(() => {
    if (!isListening) return;
    cancelledRef.current = true;
    if (intervalRef.current != null) clearInterval(intervalRef.current);
    intervalRef.current = null;
    setIsListening(false);
    setIsFinalizing(false);
    teardown();
  }, [isListening, teardown]);
```

Change the final return statement from:

```javascript
  return { supported, isListening, isFinalizing, amplitude, start, stop };
```

to:

```javascript
  return { supported, isListening, isFinalizing, amplitude, start, stop, cancel };
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/useSpeechToText.test.js`
Expected: PASS, all tests green (15 total).

- [ ] **Step 5: Write the failing test for `MicButton`'s `onCancelReady`**

Add `cancel: jest.fn()` to the `mockHookState` object in `app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`'s `beforeEach`:

```javascript
    mockHookState = {
      supported: true,
      isListening: false,
      isFinalizing: false,
      amplitude: 0,
      start: jest.fn(),
      stop: jest.fn(),
      cancel: jest.fn(),
    };
```

Add this test to the file:

```jsx
  it("reports its cancel function via onCancelReady", () => {
    const onCancelReady = jest.fn();
    renderMic({ onCancelReady });
    expect(onCancelReady).toHaveBeenCalledWith(mockHookState.cancel);
  });
```

- [ ] **Step 6: Run test to verify it fails**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`
Expected: FAIL — `onCancelReady` was never called (prop doesn't exist yet).

- [ ] **Step 7: Add `onCancelReady` to `MicButton`**

In `app/frontend/features/Chat/Box/MicButton.jsx`, change the function signature from:

```javascript
export function MicButton({ onListeningChange = () => {}, onError = () => {} }) {
```

to:

```javascript
export function MicButton({
  onListeningChange = () => {},
  onError = () => {},
  onCancelReady = () => {},
}) {
```

Change the hook destructuring from:

```javascript
  const { supported, isListening, isFinalizing, amplitude, start, stop } =
    useSpeechToText({ onTranscriptChange: handleTranscriptChange, onError });
```

to:

```javascript
  const { supported, isListening, isFinalizing, amplitude, start, stop, cancel } =
    useSpeechToText({ onTranscriptChange: handleTranscriptChange, onError });
```

Add a new effect right after the existing `onListeningChange` effect:

```javascript
  useEffect(() => {
    onListeningChange(isListening || isFinalizing);
  }, [isListening, isFinalizing, onListeningChange]);

  useEffect(() => {
    onCancelReady(cancel);
  }, [cancel, onCancelReady]);
```

- [ ] **Step 8: Run test to verify it passes**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`
Expected: PASS, all tests green (13 total).

- [ ] **Step 9: Write the failing test for `ClearButton`'s `onCancelRecording`**

Add this `describe` block to `app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx`, at the end of the file (before the closing `});` of the outer `describe("ClearButton", ...)`):

```jsx
  describe("cancel recording", () => {
    it("calls onCancelRecording after the full 3-second hold", () => {
      const onCancelRecording = jest.fn();
      seedText("hello");
      render(
        <HoldStateProvider>
          <ClearButton onCancelRecording={onCancelRecording} />
        </HoldStateProvider>,
      );
      flushUpdateListeners();

      const btn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      act(() => {
        jest.advanceTimersByTime(3250);
        const cbs = window.__rafQueue;
        window.__rafQueue = [];
        cbs.forEach((cb) => cb(performance.now()));
      });

      expect(onCancelRecording).toHaveBeenCalled();
    });
  });
```

- [ ] **Step 10: Run test to verify it fails**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx`
Expected: FAIL — `onCancelRecording` was never called (prop doesn't exist yet).

- [ ] **Step 11: Add `onCancelRecording` to `ClearButton`**

In `app/frontend/features/Chat/Box/ClearButton.jsx`, change the function signature from:

```javascript
export function ClearButton({ isTouch, committedLines = [], onClearLines = () => {} }) {
```

to:

```javascript
export function ClearButton({
  isTouch,
  committedLines = [],
  onClearLines = () => {},
  onCancelRecording = () => {},
}) {
```

Change the `onComplete` callback from:

```javascript
  const onComplete = useCallback(() => {
    editor.update(() => {
      $getRoot().clear();
      $getRoot().append($createParagraphNode());
    });
    onClearLines();
    editor.focus();
  }, [editor, onClearLines]);
```

to:

```javascript
  const onComplete = useCallback(() => {
    editor.update(() => {
      $getRoot().clear();
      $getRoot().append($createParagraphNode());
    });
    onClearLines();
    onCancelRecording();
    editor.focus();
  }, [editor, onClearLines, onCancelRecording]);
```

- [ ] **Step 12: Run test to verify it passes**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx`
Expected: PASS, all tests green.

- [ ] **Step 13: Write the failing integration test**

Add this test to `app/frontend/features/Chat/Box/__tests__/index.test.jsx`, inside the existing `describe("mic dictation wiring", ...)` block:

```jsx
  it("cancels an active mic session when hold-to-clear completes", async () => {
    jest.useFakeTimers();
    jest.setSystemTime(new Date("2026-04-20T10:00:00Z"));
    window.__rafQueue = [];
    window.requestAnimationFrame = jest.fn((cb) => {
      window.__rafQueue.push(cb);
      return window.__rafQueue.length;
    });
    window.cancelAnimationFrame = jest.fn();

    try {
      renderChatBox();
      simulateConnected();
      const { $getRoot } = require("lexical");
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => "hello"),
        clear: jest.fn(),
        append: jest.fn(),
        selectEnd: jest.fn(),
      });
      mockEditor.updateListeners.forEach((l) => {
        act(() => {
          l({ editorState: { read: (fn) => fn() } });
        });
      });

      await act(async () => {
        screen.getByRole("button", { name: /start dictation/i }).click();
        await Promise.resolve();
        await Promise.resolve();
      });
      expect(
        screen.getByRole("button", { name: /stop dictation/i }),
      ).toBeInTheDocument();

      const clearBtn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        clearBtn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      act(() => {
        jest.advanceTimersByTime(3250);
        const cbs = window.__rafQueue;
        window.__rafQueue = [];
        cbs.forEach((cb) => cb(performance.now()));
      });

      expect(
        screen.getByRole("button", { name: /start dictation/i }),
      ).toBeInTheDocument();
    } finally {
      jest.useRealTimers();
    }
  });
```

- [ ] **Step 14: Run test to verify it fails**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/index.test.jsx`
Expected: FAIL — the mic button is still showing "Stop dictation" after the hold-to-clear completes (nothing wires `ClearButton` to the mic session yet).

- [ ] **Step 15: Wire `ClearButton` and `MicButton` together in `Pill`**

In `app/frontend/features/Chat/Box/index.jsx`, add a ref inside `Pill`, right after `const { cableConnected } = useCareApp();`:

```javascript
  const micCancelRef = useRef(() => {});
```

Change the button row from:

```jsx
      <ClearButton
        isTouch={isTouch}
        committedLines={committedLines}
        onClearLines={onResetLines}
      />
      <MicButton onListeningChange={onListeningChange} onError={onMicError} />
```

to:

```jsx
      <ClearButton
        isTouch={isTouch}
        committedLines={committedLines}
        onClearLines={onResetLines}
        onCancelRecording={() => micCancelRef.current()}
      />
      <MicButton
        onListeningChange={onListeningChange}
        onError={onMicError}
        onCancelReady={(fn) => {
          micCancelRef.current = fn;
        }}
      />
```

- [ ] **Step 16: Run test to verify it passes**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/index.test.jsx`
Expected: PASS, all tests green (73 total).

Then run the full `Chat/Box` suite:

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box`
Expected: PASS, all suites green.

- [ ] **Step 17: Commit**

```bash
git add app/frontend/features/Chat/Box/useSpeechToText.js app/frontend/features/Chat/Box/MicButton.jsx app/frontend/features/Chat/Box/ClearButton.jsx app/frontend/features/Chat/Box/index.jsx app/frontend/features/Chat/Box/__tests__/useSpeechToText.test.js app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx app/frontend/features/Chat/Box/__tests__/index.test.jsx
git commit -m "feat: cancel an active mic recording when hold-to-clear completes"
```

---

### Task 11: Auto-stop the mic session when the cable disconnects mid-listening

**Not part of the original 8-task plan.** Found by the final whole-feature review: `MicButton` already disables itself when `!cableConnected`, but nothing stops an *already-listening* session if the cable drops mid-recording — the button becomes unstoppable (disabled) while the mic stream and `AudioContext` stay open, only releasing on unmount.

**Files:**
- Modify: `app/frontend/features/Chat/Box/MicButton.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`

**Interfaces:**
- Consumes: `stop` (already returned by `useSpeechToText`, used internally by `MicButton` since Task 4).
- Produces: no new props or exports — purely an internal effect addition.

This calls the existing graceful `stop()` (not the `cancel()` added in Task 10) — a final transcription pass still runs so any dictated words remain in the input for review once the connection returns. `Send` is already gated on `cableConnected` separately, so this never risks an unintended submit while disconnected.

- [ ] **Step 1: Write the failing test**

Add this test to `app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`:

```jsx
  it("calls stop() when the cable disconnects while listening", () => {
    mockHookState.isListening = true;
    mockCableConnected = true;
    const { rerender } = renderMic();
    expect(mockHookState.stop).not.toHaveBeenCalled();

    mockCableConnected = false;
    rerender(<MicButton />);

    expect(mockHookState.stop).toHaveBeenCalledTimes(1);
  });

  it("does not call stop() on mount just because cableConnected starts false", () => {
    mockHookState.isListening = false;
    mockCableConnected = false;
    renderMic();
    expect(mockHookState.stop).not.toHaveBeenCalled();
  });
```

- [ ] **Step 2: Run tests to verify the first one fails**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`
Expected: FAIL on "calls stop() when the cable disconnects while listening" — `stop` was never called.

- [ ] **Step 3: Add the auto-stop effect**

In `app/frontend/features/Chat/Box/MicButton.jsx`, add a new effect right after the `onCancelReady` effect added in Task 10:

```javascript
  useEffect(() => {
    onCancelReady(cancel);
  }, [cancel, onCancelReady]);

  // Release the mic immediately if the cable drops mid-session — the
  // button becomes disabled below so tapping it to stop is no longer
  // possible. A graceful stop() still runs one final transcription pass
  // so any dictated words remain in the input for review once the
  // connection returns; Send stays gated on cableConnected separately, so
  // this never risks an unintended submit.
  useEffect(() => {
    if (!cableConnected && isListening) stop();
  }, [cableConnected, isListening, stop]);
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`
Expected: PASS, all tests green (15 total).

Then run the full `Chat/Box` suite:

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Box`
Expected: PASS, all suites green.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/MicButton.jsx app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx
git commit -m "feat: auto-stop mic dictation when the cable disconnects mid-session"
```

---

### Task 9: Also provision `Xenova/whisper-tiny` (multilingual) for a single-line model switch

**Files:**
- Modify: `bin/fetch-fe-model.mjs` (Task 2 already modified this file)
- Modify: `app/frontend/features/Chat/Box/whisperTranscriber.js` (Task 1 already created this file)

**Interfaces:**
- Consumes: `copyDirRecursive` (Task 2, already in `bin/fetch-fe-model.mjs`).
- Produces: `public/models/Xenova/whisper-tiny/**` on disk, alongside the existing `public/models/Xenova/whisper-tiny.en/**`. No change to `whisperTranscriber.js`'s runtime behavior or exports — `MODEL_ID` stays `"Xenova/whisper-tiny.en"` by default; this task only makes the multilingual alternative locally available and documents the swap.

English stays the default. This task exists so that switching to multilingual later is a one-line edit to `MODEL_ID` — not also a "go re-run the provisioning script and wait for a download" step. `Xenova/whisper-tiny` (no `.en` suffix) is the multilingual sibling at the same size class (~39M params) as `whisper-tiny.en`, so it doesn't disturb the ~1.75s re-transcription cadence the way a larger multilingual model (e.g. `whisper-base`) would.

- [ ] **Step 1: Add the second model constant and provisioning call**

In `bin/fetch-fe-model.mjs`, add this constant right after the existing `WHISPER_MODEL_DEST` line:

```javascript
const WHISPER_MULTI_MODEL_ID = "Xenova/whisper-tiny";
const WHISPER_MULTI_MODEL_DEST = join(ROOT, "public/models", WHISPER_MULTI_MODEL_ID);
```

Change `main()` from:

```javascript
  console.log(`Ensuring ${WHISPER_MODEL_ID} is cached…`);
  await pipeline("automatic-speech-recognition", WHISPER_MODEL_ID, {
    dtype: "q8",
  });

  const whisperCopied = copyDirRecursive(
    join(env.cacheDir, WHISPER_MODEL_ID),
    WHISPER_MODEL_DEST,
  );
  console.log(
    `Copied ${whisperCopied} whisper model files into ${WHISPER_MODEL_DEST}`,
  );
}
```

to:

```javascript
  console.log(`Ensuring ${WHISPER_MODEL_ID} is cached…`);
  await pipeline("automatic-speech-recognition", WHISPER_MODEL_ID, {
    dtype: "q8",
  });

  const whisperCopied = copyDirRecursive(
    join(env.cacheDir, WHISPER_MODEL_ID),
    WHISPER_MODEL_DEST,
  );
  console.log(
    `Copied ${whisperCopied} whisper model files into ${WHISPER_MODEL_DEST}`,
  );

  // Multilingual sibling, same size class — kept locally available so
  // switching whisperTranscriber.js's MODEL_ID is a one-line change with
  // no re-provisioning step required.
  console.log(`Ensuring ${WHISPER_MULTI_MODEL_ID} is cached…`);
  await pipeline("automatic-speech-recognition", WHISPER_MULTI_MODEL_ID, {
    dtype: "q8",
  });

  const whisperMultiCopied = copyDirRecursive(
    join(env.cacheDir, WHISPER_MULTI_MODEL_ID),
    WHISPER_MULTI_MODEL_DEST,
  );
  console.log(
    `Copied ${whisperMultiCopied} whisper (multilingual) model files into ${WHISPER_MULTI_MODEL_DEST}`,
  );
}
```

- [ ] **Step 2: Run the script and verify both models are provisioned**

```bash
node bin/fetch-fe-model.mjs
```

Expected: the e5-small and `whisper-tiny.en` logging (already cached from Task 2, so those steps are fast no-ops this time), followed by `Ensuring Xenova/whisper-tiny is cached…` and `Copied N whisper (multilingual) model files into .../public/models/Xenova/whisper-tiny` with `N > 0`. This downloads the new multilingual model (~40 MB) on this run.

```bash
find public/models/Xenova/whisper-tiny -type f
```

Expected: at least a `config.json`, a `tokenizer.json`/`tokenizer_config.json`, and one or more `.onnx` files under an `onnx/` subdirectory — same shape as the `.en` model's directory from Task 2.

- [ ] **Step 3: Document the switch in `whisperTranscriber.js`**

In `app/frontend/features/Chat/Box/whisperTranscriber.js`, change:

```javascript
const MODEL_ID = "Xenova/whisper-tiny.en";
```

to:

```javascript
// English-only by default. "Xenova/whisper-tiny" (no .en suffix) is the
// multilingual sibling at the same size — provisioned alongside this one
// by bin/fetch-fe-model.mjs — so switching languages is this one line.
const MODEL_ID = "Xenova/whisper-tiny.en";
```

(No behavior change — this is documentation only. Do not change the default model.)

- [ ] **Step 4: Commit**

```bash
git add bin/fetch-fe-model.mjs app/frontend/features/Chat/Box/whisperTranscriber.js
git commit -m "feat: provision multilingual whisper-tiny alongside whisper-tiny.en for a one-line model switch"
```
