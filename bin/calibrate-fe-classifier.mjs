#!/usr/bin/env node
// Precision-first calibration of the browser classifier's CATEGORY thresholds.
//
// Because the server TRUSTS a confident client prediction (skipping its own
// classify), precision of the confident set dominates — a wrong-but-confident
// prediction mis-routes the turn. This harness embeds the exported examples with
// e5-small and runs leave-one-out over the intent examples: each example is
// classified against centroids/example-sets rebuilt WITHOUT it, so we measure
// honest generalisation rather than memorisation. It sweeps the centroid +
// nearest-example thresholds and reports precision (correct / confident) and
// coverage (confident / total), recommending the thresholds with the highest
// coverage that still clear a precision target.
//
// The decision logic below intentionally mirrors
// app/frontend/features/Chat/classifier/centroidClassifier.js — keep them in
// sync. Run after bin/build-fe-centroids.mjs. Pass --write to persist the
// recommended thresholds into centroids.e5small.json.

import { pipeline } from "@huggingface/transformers";
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const SOURCE_DIR = join(ROOT, "app/frontend/features/Chat/classifier");
const OUTPUT_DIR = join(ROOT, "public/classifier");

const INTENT_CATEGORIES = [
  "customer_ops",
  "session_ops",
  "analytics",
  "lookup",
  "attendance_ops",
  "meta",
];

const PRECISION_TARGET = 0.98;

// --- vector + decision helpers (mirror vectorMath.js / centroidClassifier.js) ---

function dot(a, b) {
  let s = 0;
  for (let i = 0; i < a.length; i += 1) s += a[i] * b[i];
  return s;
}
const mag = (v) => Math.sqrt(dot(v, v));
function cosine(a, b) {
  const d = mag(a) * mag(b);
  return d === 0 ? 0 : dot(a, b) / d;
}
function meanNormalize(vectors) {
  const dim = vectors[0].length;
  const m = new Array(dim).fill(0);
  vectors.forEach((v) => v.forEach((x, i) => (m[i] += x)));
  for (let i = 0; i < dim; i += 1) m[i] /= vectors.length;
  const g = mag(m);
  return g === 0 ? m : m.map((x) => x / g);
}
function softmax(scores, temperature) {
  const keys = Object.keys(scores);
  const max = Math.max(...keys.map((k) => scores[k]));
  const exps = keys.map((k) => Math.exp((scores[k] - max) * temperature));
  const total = exps.reduce((a, e) => a + e, 0);
  return Object.fromEntries(keys.map((k, i) => [k, exps[i] / total]));
}

// Returns a category string for a confident prediction, or null (uncertain /
// :multi tie). `model` = { centroids, exampleEmbeddings } for the intent set.
function classify(embedding, model, t) {
  const scores = {};
  INTENT_CATEGORIES.forEach(
    (c) => (scores[c] = cosine(embedding, model.centroids[c])),
  );
  const probs = softmax(scores, t.temperature);
  const sorted = Object.entries(probs).sort((a, b) => b[1] - a[1]);
  const [topCat, top] = sorted[0];
  const second = sorted[1] ? sorted[1][1] : 0;
  const margin = top - second;

  if (
    top >= t.multiMinProbability &&
    second >= t.multiMinProbability &&
    margin < t.multiMaxMargin
  ) {
    return null; // tie → defer
  }
  if (top >= t.probabilityThreshold && margin >= t.probabilityMargin)
    return topCat;

  // nearest-example pass
  const best = {};
  INTENT_CATEGORIES.forEach((c) => {
    best[c] = Math.max(
      ...model.exampleEmbeddings[c].map((e) => cosine(embedding, e)),
    );
  });
  const ns = Object.entries(best).sort((a, b) => b[1] - a[1]);
  const [nTop, nTopScore] = ns[0];
  const nSecond = ns[1] ? ns[1][1] : 0;
  if (
    nTopScore >= t.nearestExampleThreshold &&
    nTopScore - nSecond >= t.nearestExampleMargin
  ) {
    return nTop;
  }
  return null;
}

// --- main ---

async function main() {
  const examples = JSON.parse(
    readFileSync(join(SOURCE_DIR, "examples.json"), "utf8"),
  );
  const extractor = await pipeline("feature-extraction", examples.model, {
    dtype: "q8",
  });
  const embed = async (text) => {
    const out = await extractor(text, { pooling: "mean", normalize: true });
    return Array.from(out.data);
  };

  // Embed every intent example once, retaining its true label.
  const labeled = [];
  for (const category of INTENT_CATEGORIES) {
    for (const phrase of examples.examples[category]) {
      labeled.push({ category, phrase, embedding: await embed(phrase) });
    }
  }
  console.log(`Embedded ${labeled.length} intent examples.\n`);

  // Rebuild the intent model excluding one example index (leave-one-out).
  const modelWithout = (excludeIndex) => {
    const centroids = {};
    const exampleEmbeddings = {};
    INTENT_CATEGORIES.forEach((category) => {
      const embs = labeled
        .map((row, i) =>
          row.category === category && i !== excludeIndex
            ? row.embedding
            : null,
        )
        .filter(Boolean);
      centroids[category] = meanNormalize(embs);
      exampleEmbeddings[category] = embs;
    });
    return { centroids, exampleEmbeddings };
  };

  const evaluate = (t) => {
    let confident = 0;
    let correct = 0;
    labeled.forEach((row, i) => {
      const predicted = classify(row.embedding, modelWithout(i), t);
      if (predicted === null) return;
      confident += 1;
      if (predicted === row.category) correct += 1;
    });
    return {
      coverage: confident / labeled.length,
      precision: confident === 0 ? 1 : correct / confident,
    };
  };

  // Sweep the safety-critical knobs around the e5-large defaults.
  const grid = {
    probabilityThreshold: [0.34, 0.38, 0.42, 0.46, 0.5],
    probabilityMargin: [0.08, 0.12, 0.15, 0.2, 0.25],
    nearestExampleThreshold: [0.78, 0.82, 0.86, 0.9],
    nearestExampleMargin: [0.02, 0.04, 0.06],
  };
  const base = {
    temperature: 20.0,
    multiMinProbability: 0.2,
    multiMaxMargin: 0.1,
  };

  let best = null;
  for (const probabilityThreshold of grid.probabilityThreshold) {
    for (const probabilityMargin of grid.probabilityMargin) {
      for (const nearestExampleThreshold of grid.nearestExampleThreshold) {
        for (const nearestExampleMargin of grid.nearestExampleMargin) {
          const t = {
            ...base,
            probabilityThreshold,
            probabilityMargin,
            nearestExampleThreshold,
            nearestExampleMargin,
          };
          const { precision, coverage } = evaluate(t);
          if (
            precision >= PRECISION_TARGET &&
            (!best || coverage > best.coverage)
          ) {
            best = { t, precision, coverage };
          }
        }
      }
    }
  }

  if (!best) {
    console.log(
      `No threshold combination reached precision ${PRECISION_TARGET}. Loosen the target or add examples.`,
    );
    process.exit(1);
  }

  console.log(
    `Recommended (precision ${best.precision.toFixed(3)}, coverage ${best.coverage.toFixed(3)}):`,
  );
  console.log(JSON.stringify(best.t, null, 2));

  if (process.argv.includes("--write")) {
    const path = join(OUTPUT_DIR, "centroids.e5small.json");
    const json = JSON.parse(readFileSync(path, "utf8"));
    json.thresholds = { ...json.thresholds, ...best.t };
    writeFileSync(path, `${JSON.stringify(json)}\n`);
    console.log(`\nWrote recommended category thresholds into ${path}.`);
    console.log(
      "NOTE: cueMarginHigh/cueMarginLow/topicMargin (discourse) are not tuned here.",
    );
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
