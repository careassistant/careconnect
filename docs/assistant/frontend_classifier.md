# Frontend (transformers.js) classification

The assistant classifies each turn's intent (category) and whether it continues
the prior turn (topic-shift). Both are **bi-encoder** computations that
historically ran server-side on every turn using `intfloat/multilingual-e5-large`
(via Informers), with a Mistral Small LLM fallback when the centroid classifier
was unsure.

To cut latency and server/LLM cost, the bi-encoder stage now also runs **in the
browser** using [transformers.js](https://huggingface.co/docs/transformers.js/)
with `Xenova/multilingual-e5-small` (384-dim, multilingual). The browser predicts
category + topic-shift and sends them with the message; the server **trusts a
confident, version-matched prediction** (skipping its own embed + LLM) and
**re-classifies on any miss** — stale/forged payload, low confidence, or a cold
model. On a cold first visit or unsupported browser the frontend sends no
prediction and the server classifies exactly as before. **Zero regression risk,
progressive speedup.**

## Pieces

| Concern | Location |
|---|---|
| Server trust guard | `app/domains/assistant/services/client_classification.rb` |
| Server injection points | `Orchestrator#resolve_category`, `#topic_shifted?` |
| Example source of truth + version hash | `Assistant::CategoryCentroids.frontend_examples` / `.version` |
| Example export | `rake assistant:export_centroid_examples` → `app/frontend/features/Chat/classifier/examples.json` |
| Browser classifier ports | `app/frontend/features/Chat/classifier/{centroidClassifier,discourseContinuity,vectorMath}.js` |
| Embedder + turn driver | `classifier/{embedder,model,index}.js` |
| Centroid build | `bin/build-fe-centroids.mjs` → `public/classifier/centroids.e5small.json` |
| Threshold calibration | `bin/calibrate-fe-classifier.mjs` |
| Model self-host provisioning | `bin/fetch-fe-model.mjs` → `public/models/Xenova/multilingual-e5-small/` |

## Rebuild flow (after editing `CategoryCentroids::EXAMPLES`)

```sh
bundle exec rake assistant:export_centroid_examples   # examples.json + version hash
pnpm build:centroids                                  # centroids.e5small.json (downloads model if needed)
pnpm calibrate:classifier --write                     # re-tune CATEGORY thresholds, write into the asset
```

The version hash links the three: the server only trusts a browser prediction
whose `version` matches `CategoryCentroids.version`, so a stale frontend bundle
fails safe back to server classification.

## Follow-ups

### 1. Self-host the e5-small model — **DONE**
The model (~129 MB) loads from this app's own origin, not the Hugging Face CDN.
`bin/fetch-fe-model.mjs` (npm: `pnpm fetch:model`) copies the quantized ONNX +
tokenizer into `public/models/Xenova/multilingual-e5-small/` (gitignored — too
large for the repo), and `classifier/embedder.js` sets
`env.localModelPath = "/models"` with `env.allowRemoteModels = false`, and the
ORT wasm is self-hosted too (see #4). Run `pnpm fetch:model` once per environment
as a setup/deploy step; if it hasn't run, the model simply fails to load and the
turn falls back to server classification.

NOTE: `@huggingface/transformers` MUST be excluded from Vite's `optimizeDeps`
(see `vite.config.ts`) — esbuild pre-bundling mangles onnxruntime-web's wasm
asset URLs and `pipeline()` then fails at backend init before any fetch.

### 2. Calibrate the discourse (topic-shift) thresholds
`cueMarginHigh`, `cueMarginLow`, and `topicMargin` in `centroids.e5small.json`
are still the e5-large defaults — only the **category** thresholds were
calibrated against e5-small. `bin/calibrate-fe-classifier.mjs` only sweeps the
category knobs today. Extend it (or add a sibling pass) to sweep the discourse
margins against a labeled continuation/shift set, the way DiscourseContinuity was
originally tuned (see `discourse_continuity.md`).

### 3. Widen coverage with realistic phrasings
Leave-one-out calibration over the canonical `EXAMPLES` reached precision 1.0 at
**coverage ≈0.29** — i.e. only ~29% of those short phrases get a confident local
prediction; the rest fall back to the server. Real user messages differ from the
canonical phrasings, so production coverage is unknown. Once there is traffic,
mine real (message → server-decided category) pairs into a labeled set, expand
`EXAMPLES`, and re-sweep to raise coverage while holding precision.

### 4. Self-host the onnxruntime-web WASM runtime — **DONE**
`bin/fetch-fe-model.mjs` also copies the `ort-wasm-simd-threaded.{jsep,}.{wasm,mjs}`
assets (resolved from the same node_modules so they match the bundled JS glue)
into `public/ort/` (gitignored, ~37 MB), and `embedder.js` sets
`env.backends.onnx.wasm.wasmPaths = "/ort/"`. No jsdelivr CDN dependency at
runtime. NOTE: the threaded wasm runs single-threaded unless the app is
cross-origin isolated (COOP/COEP) — fine for this workload; enabling threads is a
possible future perf tweak.

### 5. Live end-to-end verification
The change is covered by unit tests and the build/calibration scripts have been
run, but a manual `bin/dev` pass — watching a warm turn skip the server classify
in the logs — has not been done. Worth a one-time check before relying on the
cost savings in production.
