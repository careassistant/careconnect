#!/usr/bin/env node
// Provision the e5-small model into public/models/ so the browser classifier
// loads it from this app's own origin instead of the Hugging Face CDN.
//
// Ensures the model is in the transformers.js cache (downloading once if needed),
// then copies the quantized ONNX + tokenizer into the layout transformers.js
// expects under env.localModelPath:
//
//   public/models/Xenova/multilingual-e5-small/{config,tokenizer,tokenizer_config}.json
//   public/models/Xenova/multilingual-e5-small/onnx/model_quantized.onnx
//
// public/models is gitignored (the ONNX is ~129 MB), so run this once per
// environment as a setup/deploy step. If it hasn't run, embedder.js fails to
// load the model and the turn falls back to server classification.

import { env, pipeline } from "@huggingface/transformers";
import { copyFileSync, existsSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const MODEL_ID = "Xenova/multilingual-e5-small";
const FILES = [
  "config.json",
  "tokenizer.json",
  "tokenizer_config.json",
  "special_tokens_map.json", // optional — copied only if present
  "onnx/model_quantized.onnx",
];

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const DEST = join(ROOT, "public/models", MODEL_ID);

async function main() {
  // Populate the cache if it isn't already (no-op when cached). Uses the default
  // remote-allowed env at build time; the browser embedder is what runs offline.
  console.log(`Ensuring ${MODEL_ID} is cached…`);
  await pipeline("feature-extraction", MODEL_ID, { dtype: "q8" });

  const cacheModelDir = join(env.cacheDir, MODEL_ID);

  let copied = 0;
  for (const file of FILES) {
    const src = join(cacheModelDir, file);
    if (!existsSync(src)) continue; // skip optional files that weren't downloaded
    const dst = join(DEST, file);
    mkdirSync(dirname(dst), { recursive: true });
    copyFileSync(src, dst);
    copied += 1;
    console.log(`  ${file}`);
  }

  console.log(`Copied ${copied} files into ${DEST}`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
