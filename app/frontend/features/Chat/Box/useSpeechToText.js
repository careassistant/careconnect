import { useCallback, useEffect, useRef, useState } from "react";
import { transcribe } from "./whisperTranscriber";

const TARGET_SAMPLE_RATE = 16000;
const RETRANSCRIBE_INTERVAL_MS = 1750;
const SILENCE_AMPLITUDE_THRESHOLD = 0.02;
const SILENCE_STOP_MS = 2000;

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
  const cancelledRef = useRef(false);
  const hasSpokenRef = useRef(false);
  const silenceStartRef = useRef(null);
  const stopRef = useRef(() => {});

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

  // Returns the *raw* transcribe() promise so callers (scheduleInterim,
  // stop()) can share it via inFlightRef without an extra async-function
  // indirection layer. That indirection matters: stop() awaits
  // inFlightRef.current directly, and it must resolve in the same
  // microtask turn as the interim's own .then() handler below, not a turn
  // later, so a stop() that arrives while an interim pass is in flight
  // can chain its own final pass immediately once that pass settles.
  const runTranscription = useCallback(
    (isFinal) => {
      const native = concatenateSamples();
      if (native.length === 0) return Promise.resolve();
      const resampled = resampleTo16k(
        native,
        audioContextRef.current.sampleRate,
      );
      const promise = transcribe(resampled);
      promise.then(
        (text) => {
          if (!cancelledRef.current) onTranscriptChange(text, isFinal);
        },
        () => {
          if (!cancelledRef.current) onError("Transcription failed");
        },
      );
      return promise;
    },
    [concatenateSamples, onTranscriptChange, onError],
  );

  const scheduleInterim = useCallback(() => {
    if (inFlightRef.current) return; // previous interim pass still running
    const promise = runTranscription(false);
    inFlightRef.current = promise;
    // .finally() derives a new promise that rejects if `promise` rejects.
    // Nothing else consumes that derived promise, so without this .catch()
    // a failed interim transcription would surface as an unhandled
    // rejection warning. The rejection itself is already reported via
    // onError inside runTranscription; inFlightRef.current keeps storing
    // the raw `promise` untouched, since stop() awaits it directly.
    promise
      .finally(() => {
        if (inFlightRef.current === promise) inFlightRef.current = null;
      })
      .catch(() => {});
  }, [runTranscription]);

  // Auto-stops after SILENCE_STOP_MS of near-zero amplitude — but only once
  // hasSpokenRef has seen real speech at least once, so someone who simply
  // hasn't started talking yet (normal latency right after tapping the mic)
  // isn't cut off before saying anything.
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
    const amp = Math.min(1, rms * 4);
    setAmplitude(amp);

    if (amp >= SILENCE_AMPLITUDE_THRESHOLD) {
      hasSpokenRef.current = true;
      silenceStartRef.current = null;
    } else if (hasSpokenRef.current) {
      if (silenceStartRef.current == null) silenceStartRef.current = performance.now();
      if (performance.now() - silenceStartRef.current >= SILENCE_STOP_MS) {
        stopRef.current();
        return;
      }
    }

    rafRef.current = requestAnimationFrame(sampleAmplitude);
  }, []);

  const start = useCallback(async () => {
    if (!supported || isListening) return;
    cancelledRef.current = false;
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
      hasSpokenRef.current = false;
      silenceStartRef.current = null;
      processor.onaudioprocess = (event) => {
        samplesRef.current.push(
          new Float32Array(event.inputBuffer.getChannelData(0)),
        );
      };
      source.connect(processor);
      processor.connect(audioContext.destination);

      setIsListening(true);
      rafRef.current = requestAnimationFrame(sampleAmplitude);
      intervalRef.current = setInterval(
        scheduleInterim,
        RETRANSCRIBE_INTERVAL_MS,
      );
    } catch (err) {
      onError(
        err?.name === "NotAllowedError"
          ? "Microphone permission denied"
          : err?.name === "NotFoundError"
            ? "No microphone found"
            : "Could not access microphone",
      );
      teardown();
    }
  }, [
    supported,
    isListening,
    sampleAmplitude,
    scheduleInterim,
    onError,
    teardown,
  ]);

  const stop = useCallback(async () => {
    if (!isListening) return;
    if (intervalRef.current != null) clearInterval(intervalRef.current);
    intervalRef.current = null;
    setIsListening(false);
    setIsFinalizing(true);
    // A rejected transcribe() call (in-flight or final pass) is already
    // reported via onError inside runTranscription — it must not escape
    // uncaught here and skip the cleanup below. try/finally (rather than
    // wrapping the awaited promises in an extra .catch()) keeps these
    // awaits resolving in the exact same microtask turn as before, per the
    // ordering requirement described above runTranscription.
    try {
      if (inFlightRef.current) await inFlightRef.current;
      await runTranscription(true);
    } catch {
      // already reported via onError inside runTranscription
    } finally {
      setIsFinalizing(false);
      teardown();
    }
  }, [isListening, runTranscription, teardown]);

  // Read by sampleAmplitude's rAF loop to trigger the silence auto-stop
  // without adding `stop` to sampleAmplitude's own dependency list.
  stopRef.current = stop;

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

  useEffect(() => teardown, [teardown]);

  return { supported, isListening, isFinalizing, amplitude, start, stop, cancel };
}
