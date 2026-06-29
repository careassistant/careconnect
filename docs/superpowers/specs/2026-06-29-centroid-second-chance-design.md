# Centroid classifier: additive second-chance nearest-example pass

**Date:** 2026-06-29
**Status:** Approved (Approach 2)
**Goal:** Reduce how often `Assistant::CategoryClassifier` falls back to the Mistral LLM, **without regressing any existing routing accuracy**.

## Problem

`CategoryClassifier.classify` consults `CentroidClassifier.classify` first; it calls the LLM (`mistral-small`) only when the centroid result is `nil` (nothing cleared the confidence threshold) or `:multi` (a low-confidence tie).

The dominant cause of `nil` fallbacks is that each category is collapsed into a **single mean centroid**. Multi-modal categories — especially `analytics` (revenue questions + session-duration charts + customer counts) — average into a blurry vector with only middling similarity to any specific query, so it fails `PROBABILITY_THRESHOLD` (0.38) / `PROBABILITY_MARGIN` (0.15) and falls through to the LLM even when the query clearly matches one phrasing of the category.

## Approach (Approach 2 — additive second-chance)

Leave the mean-centroid path **completely unchanged**. Add a second scorer that runs **only when** the mean-centroid pass returns `nil` — i.e. only on inputs that would otherwise have gone to the LLM. The second scorer uses **nearest-example (max-pooling) cosine similarity** over each category's individual example embeddings.

By construction this can only convert former-`nil` LLM fallbacks into local answers. It can never change a currently-confident route or a `:multi` tie, so every routing eval that passes today still passes.

## Components

### `Assistant::CategoryCentroids`

Add `example_embeddings(category)` — a memoized array of **normalized** per-example embeddings for a category (the same embeddings already computed inside `compute_centroid`, now also exposed individually). The existing mean-centroid `for` is unchanged.

```ruby
def example_embeddings(category)
  example_embeddings_cache[category] ||=
    EXAMPLES.fetch(category).map { |e| normalize(Embedder.call(e)) }
end
```

### `Assistant::CentroidClassifier`

`classify` becomes two passes over a single embedding:

```ruby
def classify(message)
  embedding = Embedder.call(message)
  result    = centroid_classify(embedding)   # current logic verbatim: category | :multi | nil
  return result if result                    # confident route + :multi tie untouched
  nearest_example_classify(embedding)        # new: category | nil
rescue Embedder::Error
  nil
end
```

- `centroid_classify(embedding)` — today's mean-centroid scoring, extracted unchanged (softmax over the 6 `INTENT_CATEGORIES` mean centroids, same `:multi` detection, same threshold/margin). Returns category / `:multi` / `nil`.
- `nearest_example_classify(embedding)` — for each `INTENT_CATEGORIES` member, take the **max raw cosine** over that category's `example_embeddings`. Win if `top_score >= NEAREST_EXAMPLE_THRESHOLD` **and** `top_score - second_score >= NEAREST_EXAMPLE_MARGIN`; else `nil`. No `:multi` from this pass (a tie just falls through to the LLM, same as before).

Threshold on **raw cosine, not softmax** — interpretable bounded numbers, no temperature to tune. Initial guesses `NEAREST_EXAMPLE_THRESHOLD = 0.55`, `NEAREST_EXAMPLE_MARGIN = 0.05`, then tuned against the eval suite.

## Data flow

```
message
  └─ Embedder.call ──► embedding (computed once)
        ├─ pass 1: centroid_classify (mean centroids)
        │     ├─ category  ──► return (unchanged behavior)
        │     ├─ :multi    ──► return (→ LLM, unchanged safety net)
        │     └─ nil       ──► fall to pass 2
        └─ pass 2: nearest_example_classify (max per-example cosine)
              ├─ confident ──► return category (NEW: avoids LLM)
              └─ weak/tie  ──► nil (→ LLM, unchanged)
```

## Error handling

`Embedder::Error` from either pass is rescued in `classify` → returns `nil` (unchanged contract — caller falls back to LLM).

## Testing (TDD)

- **Unit (mocked embeddings):**
  - mean centroid misses (returns `nil`) but one example embedding matches strongly → NN pass returns that category.
  - NN tie / all-weak → still `nil`.
  - Update the existing `"delete all records"` nil test to also stub `example_embeddings` flat so it still returns `nil`.
  - Gate categories (`affirmative`/`negative`) remain excluded — they are not in `INTENT_CATEGORIES`, so neither pass can return them.
- **`:embedder` (real embedder):** a few phrasings that currently fall to the LLM but should now route locally via the NN pass.
- **`category_centroids_spec`:** `example_embeddings` returns normalized per-example vectors, memoized.
- **Guardrail:** the full `category_routing_eval_spec` (real embedder + VCR LLM) must stay green; tune `NEAREST_EXAMPLE_THRESHOLD` / `NEAREST_EXAMPLE_MARGIN` until it is.
- **Benchmark:** a lightweight `:benchmark`-tagged spec (skipped by default) that runs the eval corpus and prints the centroid-resolved vs LLM-fallback split, so the reduction is measurable.

## Files

- `app/domains/assistant/services/centroid_classifier.rb`
- `app/domains/assistant/services/category_centroids.rb`
- `spec/domains/assistant/centroid_classifier_spec.rb`
- `spec/domains/assistant/category_centroids_spec.rb`
- `app/domains/assistant/ARCHITECTURE.md` (note the second-chance pass)

## Out of scope (YAGNI)

- Replacing the mean centroid entirely (that was Approach 1 — risks existing routes).
- Relaxing the existing mean-centroid thresholds.
- Resolving `:multi` ties locally.
