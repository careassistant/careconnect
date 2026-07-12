#!/usr/bin/env node
// Provision the e5-small model AND the onnxruntime-web wasm into public/ so the
// browser classifier runs entirely from this app's origin — no Hugging Face CDN
// (model) and no jsdelivr CDN (ORT wasm) at runtime.
//
//   public/models/Xenova/multilingual-e5-small/{config,tokenizer,tokenizer_config}.json
//   public/models/Xenova/multilingual-e5-small/onnx/model_quantized.onnx
//   public/ort/ort-wasm-simd-threaded.{jsep,}.{wasm,mjs}
//
// public/models and public/ort are gitignored (the ONNX is ~129 MB, the wasm
// ~37 MB), so run this once per environment (pnpm fetch:model) as a setup/deploy
// step. The ORT wasm MUST come from this same node_modules so it matches the JS
// glue transformers.js bundles; copying a mismatched version would break loading.
// If the assets are absent, embedder.js fails to load and the turn falls back to
// server classification.

import { env, pipeline } from "@huggingface/transformers";
import { copyFileSync, existsSync, mkdirSync, readdirSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const MODEL_ID = "Xenova/multilingual-e5-small";
const MODEL_FILES = [
  "config.json",
  "tokenizer.json",
  "tokenizer_config.json",
  "special_tokens_map.json", // optional — copied only if present
  "onnx/model_quantized.onnx",
];

// asyncify is what the ORT wasm backend requests as of onnxruntime-web 1.26
// (bundled by transformers.js); jsep and plain builds are kept as fallbacks for
// other execution providers. The small .mjs glue sits next to each .wasm.
const ORT_FILES = [
  "ort-wasm-simd-threaded.asyncify.wasm",
  "ort-wasm-simd-threaded.asyncify.mjs",
  "ort-wasm-simd-threaded.jsep.wasm",
  "ort-wasm-simd-threaded.jsep.mjs",
  "ort-wasm-simd-threaded.wasm",
  "ort-wasm-simd-threaded.mjs",
];

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const MODEL_DEST = join(ROOT, "public/models", MODEL_ID);
const ORT_DEST = join(ROOT, "public/ort");

const WHISPER_MODEL_ID = "Xenova/whisper-tiny.en";
const WHISPER_MODEL_DEST = join(ROOT, "public/models", WHISPER_MODEL_ID);

const WHISPER_MULTI_MODEL_ID = "Xenova/whisper-tiny";
const WHISPER_MULTI_MODEL_DEST = join(ROOT, "public/models", WHISPER_MULTI_MODEL_ID);

function copyAll(files, srcDir, destDir, label) {
  let copied = 0;
  for (const file of files) {
    const src = join(srcDir, file);
    if (!existsSync(src)) continue;
    const dst = join(destDir, file);
    mkdirSync(dirname(dst), { recursive: true });
    copyFileSync(src, dst);
    copied += 1;
    console.log(`  ${file}`);
  }
  console.log(`Copied ${copied} ${label} files into ${destDir}`);
}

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

// Resolve onnxruntime-web's dist dir via transformers (its dependent), so the
// pnpm-hashed path never has to be hardcoded.
function ortDistDir() {
  const require = createRequire(import.meta.url);
  const ortEntry = createRequire(
    require.resolve("@huggingface/transformers"),
  ).resolve("onnxruntime-web");
  return dirname(ortEntry);
}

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

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
