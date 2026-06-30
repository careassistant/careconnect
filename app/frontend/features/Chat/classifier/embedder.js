// Lazy in-browser e5-small embedder (transformers.js). The model (~110 MB
// quantized) downloads once and is cached by the browser; the first call is the
// cold-start cost. Mean pooling + L2 normalize must match bin/build-fe-centroids.mjs
// exactly so runtime queries land in the same space as the prebuilt centroids.

import { env, pipeline } from "@huggingface/transformers";

const MODEL_ID = "Xenova/multilingual-e5-small";

// Self-host the model from this app's origin (public/models, provisioned by
// bin/fetch-fe-model.mjs) instead of the Hugging Face CDN. If the assets aren't
// present, the load fails and the caller falls back to server classification.
env.allowLocalModels = true;
env.localModelPath = "/models";
env.allowRemoteModels = false;

let extractorPromise = null;
let ready = false;

// Kick off (or reuse) the model download. Safe to call eagerly on page load to
// warm the cache during idle time.
export function warmUp() {
  if (!extractorPromise) {
    extractorPromise = pipeline("feature-extraction", MODEL_ID, {
      dtype: "q8",
    }).then((extractor) => {
      ready = true;
      return extractor;
    });
  }
  return extractorPromise;
}

// True once the model has finished loading. Callers use this to decide whether
// to classify locally or send with no prediction (graceful server fallback).
export function isReady() {
  return ready;
}

export async function embed(text) {
  const extractor = await warmUp();
  const output = await extractor(text, { pooling: "mean", normalize: true });
  return Array.from(output.data);
}
