// Lazy in-browser Whisper transcriber (transformers.js) — mirrors
// classifier/embedder.js's warmUp/isReady/embed shape. The model (~40 MB
// quantized) is self-hosted (see bin/fetch-fe-model.mjs) and downloads once;
// the browser caches it after that. No audio or model data ever leaves the
// browser at runtime (env.allowRemoteModels = false below).

import { env, pipeline } from "@huggingface/transformers";

// English-only by default. "Xenova/whisper-tiny" (no .en suffix) is the
// multilingual sibling at the same size — provisioned alongside this one
// by bin/fetch-fe-model.mjs — so switching languages is this one line.
const MODEL_ID = "Xenova/whisper-tiny.en";

env.allowLocalModels = true;
env.localModelPath = "/models";
env.allowRemoteModels = false;
if (env.backends?.onnx?.wasm) {
  env.backends.onnx.wasm.wasmPaths = "/ort/";
  // Runs the ONNX inference session in a worker thread instead of the
  // main thread — without this, a Whisper inference pass can block the
  // main thread long enough to starve unrelated work (e.g. ActionCable's
  // ping processing), which was observed to trigger a spurious cable
  // reconnect mid-recording.
  env.backends.onnx.wasm.proxy = true;
}

let transcriberPromise = null;
let ready = false;

// Kick off (or reuse) the model download. Safe to call eagerly on page load
// to warm the cache during idle time.
export function warmUp() {
  if (!transcriberPromise) {
    transcriberPromise = pipeline("automatic-speech-recognition", MODEL_ID, {
      dtype: "q8",
      // Works around an onnxruntime-web graph-optimization bug where the
      // DequantizeLinear->MatMul fusion into MatMulNBits fails with
      // "Missing required scale" on this model's legacy per-tensor
      // quantized embed_tokens weight.
      session_options: { graphOptimizationLevel: "disabled" },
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
