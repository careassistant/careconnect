// Browser port of Ruby Assistant::DiscourseContinuity#topic_shift? — decides
// whether the current message starts a NEW topic or CONTINUES the prior user
// turn, using the same relative-margin idiom (cue margin vs continuation/
// new_request centroids; topic margin vs the mean-of-intent background).
//
// Pure: callers supply the already-computed embeddings. Thresholds in
// `model.thresholds` are calibrated for e5-small.

import { cosine, meanNormalize } from "./vectorMath";

// Memoised background centroid (mean of intent centroids, normalised), mirroring
// DiscourseContinuity#background_centroid.
function backgroundCentroid(model) {
  if (!model._backgroundCentroid) {
    model._backgroundCentroid = meanNormalize(
      model.intentCategories.map((c) => model.centroids[c]),
    );
  }
  return model._backgroundCentroid;
}

export function scoreTopicShift(currEmbedding, prevEmbedding, model) {
  const { centroids } = model;
  const contSim = cosine(currEmbedding, centroids.continuation);
  const newSim = cosine(currEmbedding, centroids.new_request);
  const topicSim = cosine(currEmbedding, prevEmbedding);

  return {
    cueMargin: contSim - newSim,
    topicMargin: topicSim - cosine(currEmbedding, backgroundCentroid(model)),
  };
}

// True when the current message is a topic SHIFT (false = continuation),
// mirroring DiscourseContinuity#topic_shift?. Empty-message handling lives in the
// caller, which holds the raw text.
export function detectTopicShift(currEmbedding, prevEmbedding, model) {
  const t = model.thresholds;
  const { cueMargin, topicMargin } = scoreTopicShift(
    currEmbedding,
    prevEmbedding,
    model,
  );

  if (cueMargin >= t.cueMarginHigh) return false; // clearly a follow-up
  if (cueMargin <= t.cueMarginLow) return true; // clearly self-contained

  return topicMargin < t.topicMargin; // ambiguous → topical overlap breaks the tie
}
