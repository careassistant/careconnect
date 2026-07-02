#!/usr/bin/env node
// Build the browser classifier's centroid asset from the Ruby-exported
// examples.json. Embeds every example with e5-small (mean pool + L2 normalize —
// MUST match app/frontend/features/Chat/classifier/embedder.js), then computes
// per-category centroids (mean → normalize, mirroring CategoryCentroids) and
// keeps per-example embeddings for the intent categories (nearest-example pass).
//
// Output: public/classifier/centroids.e5small.json — served statically and
// fetched at runtime (a 404 simply means "no prediction → server classifies"),
// so the Vite bundle never hard-depends on this generated file.
//   { version, model, intentCategories, centroids, exampleEmbeddings, thresholds }
//
// Re-run after `rake assistant:export_centroid_examples`. The version field is
// copied straight from examples.json so the server only trusts predictions from
// a centroid set built off the current example set.

import { pipeline } from "@huggingface/transformers";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const SOURCE_DIR = join(ROOT, "app/frontend/features/Chat/classifier");
const OUTPUT_DIR = join(ROOT, "public/classifier");

// Intent categories scored by the centroid classifier (also the background-
// centroid basis for discourse). Order mirrors CentroidClassifier::INTENT_CATEGORIES.
const INTENT_CATEGORIES = [
  "customer_ops",
  "session_ops",
  "analytics",
  "lookup",
  "attendance_ops",
  "meta",
];

// Starting thresholds = the e5-large constants. Re-tune with
// bin/calibrate-fe-classifier.mjs and overwrite this block before shipping.
const DEFAULT_THRESHOLDS = {
  temperature: 20.0,
  probabilityThreshold: 0.38,
  probabilityMargin: 0.15,
  multiMinProbability: 0.2,
  multiMaxMargin: 0.1,
  nearestExampleThreshold: 0.55,
  nearestExampleMargin: 0.05,
  cueMarginHigh: 0.02,
  cueMarginLow: -0.02,
  topicMargin: 0.05,
};

function magnitude(v) {
  return Math.sqrt(v.reduce((acc, x) => acc + x * x, 0));
}

function meanNormalize(vectors) {
  const dim = vectors[0].length;
  const means = new Array(dim).fill(0);
  vectors.forEach((vec) => vec.forEach((x, i) => (means[i] += x)));
  for (let i = 0; i < dim; i += 1) means[i] /= vectors.length;
  const mag = magnitude(means);
  return mag === 0 ? means : means.map((x) => x / mag);
}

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

  const centroids = {};
  const exampleEmbeddings = {};

  for (const [category, phrases] of Object.entries(examples.examples)) {
    const embeddings = [];
    for (const phrase of phrases) embeddings.push(await embed(phrase));
    centroids[category] = meanNormalize(embeddings);
    if (INTENT_CATEGORIES.includes(category))
      exampleEmbeddings[category] = embeddings;
  }

  const payload = {
    version: examples.version,
    model: examples.model,
    intentCategories: INTENT_CATEGORIES,
    centroids,
    exampleEmbeddings,
    thresholds: DEFAULT_THRESHOLDS,
  };

  mkdirSync(OUTPUT_DIR, { recursive: true });
  const outPath = join(OUTPUT_DIR, "centroids.e5small.json");
  writeFileSync(outPath, `${JSON.stringify(payload)}\n`);
  console.log(
    `Wrote ${outPath} (version ${payload.version.slice(0, 12)}…, ` +
      `${Object.keys(centroids).length} centroids, ` +
      `${Object.keys(exampleEmbeddings).length} example sets)`,
  );
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
