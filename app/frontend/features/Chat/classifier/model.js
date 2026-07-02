// Loads the prebuilt e5-small centroid model that bin/build-fe-centroids.mjs
// writes to public/classifier/centroids.e5small.json. Fetched once and memoised.
// A missing/!ok response (e.g. the asset was never built) resolves to null, so
// the caller simply sends no prediction and the server classifies — the
// graceful-fallback contract.

const MODEL_URL = "/classifier/centroids.e5small.json";

let modelPromise = null;

export function loadModel() {
  if (!modelPromise) {
    modelPromise = fetch(MODEL_URL)
      .then((res) => (res.ok ? res.json() : null))
      .catch(() => null);
  }
  return modelPromise;
}
