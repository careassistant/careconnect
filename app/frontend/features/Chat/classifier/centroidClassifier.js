// Browser port of Ruby Assistant::CentroidClassifier — the two-pass intent
// classifier (softmax mean-centroid → nearest-example cosine). It runs entirely
// in e5-small space; thresholds in `model.thresholds` are calibrated for that
// model, NOT reused from the server's e5-large constants.
//
// Returns `{ category, topProb, margin }` for a confident prediction, or `null`
// when uncertain — including a centroid `:multi` tie, which (matching
// CategoryClassifier.classify) means "defer", so the browser sends no category
// and the server decides.

import { cosine, softmaxProbabilities } from "./vectorMath";

const MULTI = Symbol("multi");

// Pass 1: mean-centroid softmax. Returns `{ category, topProb, margin }`, MULTI
// (low-confidence tie), or null.
function centroidPass(embedding, model) {
  const { intentCategories, centroids, thresholds: t } = model;

  const scores = {};
  intentCategories.forEach((category) => {
    scores[category] = cosine(embedding, centroids[category]);
  });

  const probs = softmaxProbabilities(scores, t.temperature);
  const sorted = Object.entries(probs).sort((a, b) => b[1] - a[1]);

  const [topCategory, topProb] = sorted[0];
  const secondProb = sorted[1] ? sorted[1][1] : 0;
  const margin = topProb - secondProb;

  if (
    topProb >= t.multiMinProbability &&
    secondProb >= t.multiMinProbability &&
    margin < t.multiMaxMargin
  ) {
    return MULTI;
  }

  if (topProb >= t.probabilityThreshold && margin >= t.probabilityMargin) {
    return { category: topCategory, topProb, margin };
  }

  return null;
}

// Pass 2: nearest-example (max-pool) on raw cosine. Runs only when pass 1 is
// null, so it can only convert former server fallbacks.
function nearestExamplePass(embedding, model) {
  const { intentCategories, exampleEmbeddings, thresholds: t } = model;

  const best = {};
  intentCategories.forEach((category) => {
    best[category] = Math.max(
      ...exampleEmbeddings[category].map((example) =>
        cosine(embedding, example),
      ),
    );
  });

  const sorted = Object.entries(best).sort((a, b) => b[1] - a[1]);
  const [topCategory, top] = sorted[0];
  const second = sorted[1] ? sorted[1][1] : 0;

  if (
    top >= t.nearestExampleThreshold &&
    top - second >= t.nearestExampleMargin
  ) {
    return { category: topCategory, topProb: top, margin: top - second };
  }

  return null;
}

export function classifyCategory(embedding, model) {
  const first = centroidPass(embedding, model);
  if (first === MULTI) return null; // tie → uncertain → defer to server
  if (first) return first;

  return nearestExamplePass(embedding, model);
}
