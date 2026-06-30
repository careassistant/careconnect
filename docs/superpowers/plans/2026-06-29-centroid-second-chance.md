# Centroid Second-Chance Nearest-Example Pass Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Cut how often `Assistant::CategoryClassifier` falls back to the Mistral LLM by adding a nearest-example scoring pass that runs only when the existing mean-centroid pass returns `nil`, with zero change to currently-confident routes.

**Architecture:** `CentroidClassifier.classify` runs two passes over one embedding: the existing mean-centroid scorer (unchanged), then — only on its `nil` result — a max-pooling nearest-example cosine scorer thresholded on raw cosine. `CategoryCentroids` exposes per-example embeddings the new pass needs.

**Tech Stack:** Ruby, Rails, RSpec, FactoryBot, `informers` local embeddings via `VectorEmbedding::Model` (no API cost), ros-apartment multi-tenancy.

## Global Constraints

- Ruby commands MUST be prefixed with `with-rvm` (RVM is a shell function not sourced in non-interactive shells). Run specs as `with-rvm bin/rspec <path>`.
- Freeze constant values; prefer symbols for hash/default values (per project CLAUDE.md).
- Run rubocop on changed Ruby files and fix offenses: `with-rvm bin/rubocop <files>`.
- Do NOT commit automatically — staging (`git add`) is fine; the user commits manually. The `git commit` steps below are written for reference but MUST be left to the user unless they say "commit".
- The `category_routing_eval_spec` (real embedder + VCR) is the accuracy guardrail; it must stay green.

---

### Task 1: Expose per-example embeddings from `CategoryCentroids`

**Files:**
- Modify: `app/domains/assistant/services/category_centroids.rb`
- Test: `spec/domains/assistant/category_centroids_spec.rb`

**Interfaces:**
- Produces: `Assistant::CategoryCentroids.example_embeddings(category)` → `Array<Array<Float>>`, each inner array a normalized (unit-magnitude) per-example embedding for `category`, memoized across calls.

- [ ] **Step 1: Write the failing tests**

Add inside `RSpec.describe Assistant::CategoryCentroids do`, in a new `describe ".example_embeddings"` block. Reuse the existing deterministic embedder stub pattern already used in the file:

```ruby
describe ".example_embeddings" do
  before do
    allow(Assistant::Embedder).to receive(:call) do |text|
      seed = text.hash.abs
      Array.new(10) { |i| ((seed + i) % 100) / 100.0 }
    end
  end

  after { described_class.instance_variable_set(:@example_embeddings_cache, nil) }

  it "returns one normalized vector per example" do
    embeddings = described_class.example_embeddings(:lookup)
    expect(embeddings.size).to eq(described_class::EXAMPLES.fetch(:lookup).size)
    embeddings.each do |vec|
      magnitude = Math.sqrt(vec.sum { |v| v**2 })
      expect(magnitude).to be_within(0.001).of(1.0)
    end
  end

  it "memoizes — returns the same object on repeated calls" do
    described_class.instance_variable_set(:@example_embeddings_cache, nil)
    first  = described_class.example_embeddings(:analytics)
    second = described_class.example_embeddings(:analytics)
    expect(first).to equal(second)
  end
end
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `with-rvm bin/rspec spec/domains/assistant/category_centroids_spec.rb -e "example_embeddings"`
Expected: FAIL with `NoMethodError: undefined method 'example_embeddings'`.

- [ ] **Step 3: Implement `example_embeddings` and its cache**

In `app/domains/assistant/services/category_centroids.rb`, add after the `for` method (keep `for`/`compute_centroid`/`normalize` unchanged):

```ruby
def example_embeddings(category)
  example_embeddings_cache[category] ||=
    EXAMPLES.fetch(category).map { |example| normalize(Embedder.call(example)) }
end

def example_embeddings_cache
  @example_embeddings_cache ||= {}
end
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `with-rvm bin/rspec spec/domains/assistant/category_centroids_spec.rb`
Expected: PASS (all examples, including the pre-existing ones).

- [ ] **Step 5: Rubocop**

Run: `with-rvm bin/rubocop app/domains/assistant/services/category_centroids.rb`
Expected: no offenses (fix any that appear).

- [ ] **Step 6: Stage (commit only if user asks)**

```bash
git add app/domains/assistant/services/category_centroids.rb spec/domains/assistant/category_centroids_spec.rb
# user commits: ✨ Expose per-example embeddings from CategoryCentroids
```

---

### Task 2: Add the nearest-example second-chance pass to `CentroidClassifier`

**Files:**
- Modify: `app/domains/assistant/services/centroid_classifier.rb`
- Test: `spec/domains/assistant/centroid_classifier_spec.rb`

**Interfaces:**
- Consumes: `Assistant::CategoryCentroids.example_embeddings(category)` from Task 1.
- Produces: `Assistant::CentroidClassifier.classify(message)` unchanged signature → category symbol | `:multi` | `nil`. New constants `NEAREST_EXAMPLE_THRESHOLD`, `NEAREST_EXAMPLE_MARGIN`.

- [ ] **Step 1: Write the failing unit tests (mocked embeddings)**

The existing spec stubs `CategoryCentroids.for` with `unit_vec` per category. Add the parallel stub for `example_embeddings` and new examples. Add this context to `spec/domains/assistant/centroid_classifier_spec.rb` inside `describe ".classify"`:

```ruby
context "second-chance nearest-example pass (mean centroid misses)" do
  let(:lookup_index) { Assistant::CentroidClassifier::INTENT_CATEGORIES.index(:lookup) }

  before do
    # Mean centroids: flat vectors so pass 1 (centroid_classify) returns nil.
    flat = Array.new(dim, 0.1)
    allow(Assistant::CategoryCentroids).to receive(:for).and_return(flat)

    # Per-example embeddings: only :lookup has an example that matches the query.
    allow(Assistant::CategoryCentroids).to receive(:example_embeddings) do |category|
      if category == :lookup
        [unit_vec(dim, lookup_index)]
      else
        [Array.new(dim, 0.1)]
      end
    end
  end

  it "returns the category whose nearest example matches when the mean centroid was uncertain" do
    allow(Assistant::Embedder).to receive(:call).and_return(unit_vec(dim, lookup_index))
    expect(described_class.classify("anything close to a lookup example")).to eq(:lookup)
  end

  it "returns nil when no example is close enough" do
    allow(Assistant::Embedder).to receive(:call).and_return(Array.new(dim, 0.1))
    expect(described_class.classify("nothing matches")).to be_nil
  end
end
```

Also fix the **existing** `"when no centroid clears the confidence threshold"` test so the new pass cannot rescue it — add an `example_embeddings` stub returning flat vectors:

```ruby
context "when no centroid clears the confidence threshold" do
  it "returns nil so the caller falls back to LLM" do
    flat_vec = Array.new(dim, 0.1)
    allow(Assistant::Embedder).to receive(:call).and_return(flat_vec)
    allow(Assistant::CategoryCentroids).to receive(:example_embeddings).and_return([flat_vec])
    expect(described_class.classify("delete all records")).to be_nil
  end
end
```

- [ ] **Step 2: Run tests to verify the new ones fail**

Run: `with-rvm bin/rspec spec/domains/assistant/centroid_classifier_spec.rb -e "second-chance"`
Expected: FAIL — `classify` currently returns `nil` for the matching case (no second pass yet).

- [ ] **Step 3: Implement the two-pass structure**

Rewrite `classify` and extract the existing logic into `centroid_classify`; add `nearest_example_classify` and the two constants. Replace lines 5–38 region accordingly:

```ruby
module Assistant
  module CentroidClassifier
    TEMPERATURE           = 20.0
    PROBABILITY_THRESHOLD = 0.38  # top category must reach this share to win
    PROBABILITY_MARGIN    = 0.15  # top must lead second by this many percentage points
    MULTI_MIN_PROBABILITY = 0.20  # both top categories need this share for :multi
    MULTI_MAX_MARGIN      = 0.10  # top two must be within this pp gap for :multi

    # Second-chance nearest-example pass: raw-cosine thresholds (not softmax).
    NEAREST_EXAMPLE_THRESHOLD = 0.55  # closest example must reach this cosine to win
    NEAREST_EXAMPLE_MARGIN    = 0.05  # closest must lead the runner-up category by this much

    INTENT_CATEGORIES = %i[customer_ops session_ops analytics lookup attendance_ops meta].freeze

    module_function

    # Returns a category symbol, :multi, or nil.
    # nil means "not confident — caller should fall back to LLM".
    def classify(message)
      embedding = Embedder.call(message)
      result    = centroid_classify(embedding)
      return result if result

      nearest_example_classify(embedding)
    rescue Embedder::Error
      nil
    end

    # Pass 1: mean-centroid scoring (unchanged behavior). category | :multi | nil.
    def centroid_classify(embedding)
      scores = INTENT_CATEGORIES.index_with do |category|
        cosine_similarity(embedding, CategoryCentroids.for(category))
      end

      probs  = softmax_probabilities(scores)
      sorted = probs.sort_by { |_, p| -p }

      top_category, top_prob = sorted[0]
      _, second_prob         = sorted[1] || [nil, 0.0]
      margin                 = top_prob - second_prob.to_f

      return :multi if top_prob    >= MULTI_MIN_PROBABILITY &&
                       second_prob >= MULTI_MIN_PROBABILITY &&
                       margin       < MULTI_MAX_MARGIN

      return top_category if top_prob >= PROBABILITY_THRESHOLD && margin >= PROBABILITY_MARGIN

      nil
    end
    private_class_method :centroid_classify

    # Pass 2: nearest-example (max-pooling) scoring on raw cosine. category | nil.
    # Runs only on pass-1 nil, so it can only convert former LLM fallbacks.
    def nearest_example_classify(embedding)
      best = INTENT_CATEGORIES.index_with do |category|
        CategoryCentroids.example_embeddings(category)
          .map { |example| cosine_similarity(embedding, example) }
          .max
      end

      sorted              = best.sort_by { |_, score| -score }
      top_category, top   = sorted[0]
      _, second           = sorted[1] || [nil, -1.0]

      return top_category if top >= NEAREST_EXAMPLE_THRESHOLD &&
                             (top - second) >= NEAREST_EXAMPLE_MARGIN

      nil
    end
    private_class_method :nearest_example_classify
```

Keep `softmax_probabilities` and `cosine_similarity` exactly as they are below this point.

- [ ] **Step 4: Run the full classifier spec**

Run: `with-rvm bin/rspec spec/domains/assistant/centroid_classifier_spec.rb`
Expected: PASS — new second-chance tests pass; all pre-existing tests (mocked + `:embedder`) still pass because pass 1 is unchanged.

- [ ] **Step 5: Rubocop**

Run: `with-rvm bin/rubocop app/domains/assistant/services/centroid_classifier.rb`
Expected: no offenses.

- [ ] **Step 6: Stage (commit only if user asks)**

```bash
git add app/domains/assistant/services/centroid_classifier.rb spec/domains/assistant/centroid_classifier_spec.rb
# user commits: ✨ Add nearest-example second-chance pass to CentroidClassifier
```

---

### Task 3: Real-embedder coverage, eval guardrail tuning, benchmark, and docs

**Files:**
- Test: `spec/domains/assistant/centroid_classifier_spec.rb` (add `:embedder` cases)
- Test: `spec/domains/assistant/category_routing_eval_spec.rb` (guardrail — run, do not edit unless tuning reveals a needed example)
- Modify (only if tuning requires): `app/domains/assistant/services/centroid_classifier.rb` (threshold constants), `app/domains/assistant/services/category_centroids.rb` (add examples)
- Modify: `app/domains/assistant/ARCHITECTURE.md`

**Interfaces:**
- Consumes: `CentroidClassifier.classify` and `CategoryClassifier.classify` from Tasks 1–2.

- [ ] **Step 1: Add real-embedder cases that should now resolve locally**

Append to `spec/domains/assistant/centroid_classifier_spec.rb` a new `:embedder` context. These are phrasings plausibly missed by the mean centroid but matched by a nearest example. After running, keep only the ones that pass with tuned thresholds (delete any that prove genuinely ambiguous rather than loosening thresholds):

```ruby
context "second-chance pass resolves former LLM fallbacks (real embedder)", :embedder do
  before { allow(Assistant::CategoryCentroids).to receive(:for).and_call_original }

  {
    "look up customer John" => :lookup,
    "register new patient"  => :customer_ops,
    "complete session"      => :session_ops
  }.each do |message, expected|
    it "classifies #{message.inspect} as :#{expected}" do
      expect(described_class.classify(message)).to eq(expected)
    end
  end
end
```

- [ ] **Step 2: Run the new cases and the eval guardrail together**

Run: `with-rvm bin/rspec spec/domains/assistant/centroid_classifier_spec.rb spec/domains/assistant/category_routing_eval_spec.rb`
Expected: PASS. If a `category_routing_eval` case regresses (a former-nil now routes wrong), tune `NEAREST_EXAMPLE_THRESHOLD` up (toward 0.60–0.65) and/or `NEAREST_EXAMPLE_MARGIN` up (toward 0.08) in `centroid_classifier.rb`, then re-run. Do NOT loosen `PROBABILITY_THRESHOLD`/`PROBABILITY_MARGIN`. Repeat until green.

- [ ] **Step 3: Add the fallback-rate benchmark (skipped by default)**

Create the visibility benchmark as a new context at the bottom of `spec/domains/assistant/centroid_classifier_spec.rb`:

```ruby
context "fallback-rate benchmark", :embedder, :benchmark do
  before { allow(Assistant::CategoryCentroids).to receive(:for).and_call_original }

  it "reports how many eval-corpus messages the centroid classifier resolves without the LLM" do
    messages = %w[
      report summary revenue\ this\ week find\ Bob queue\ Carl
      finish\ session\ S-ABC look\ up\ customer\ John register\ new\ patient
      mark\ Jane\ late\ today what\ can\ you\ do
    ]
    resolved = messages.count { |m| !described_class.classify(m).nil? }
    puts "[centroid benchmark] #{resolved}/#{messages.size} resolved locally (#{messages.size - resolved} → LLM)"
    expect(resolved).to be_positive
  end
end
```

Run on demand: `with-rvm bin/rspec spec/domains/assistant/centroid_classifier_spec.rb -t benchmark`
Expected: prints the resolved/total split; passes.

- [ ] **Step 4: Confirm benchmark is excluded from default runs**

Run: `with-rvm bin/rspec spec/domains/assistant/centroid_classifier_spec.rb`
Expected: the `:benchmark` example does not run unless `-t benchmark` is passed. If the project does not already filter `:benchmark`, tag the example with `skip: "run with -t benchmark"` instead so default runs stay fast.

- [ ] **Step 5: Document the second-chance pass in ARCHITECTURE.md**

In `app/domains/assistant/ARCHITECTURE.md`, find the `CentroidClassifier` description and add one sentence:

> `CentroidClassifier` now runs two passes over one embedding: the mean-centroid scorer, then — only on its `nil` result — a nearest-example (max-pooling) raw-cosine pass that converts would-be LLM fallbacks into local categories without changing any confident route or `:multi` tie.

- [ ] **Step 6: Rubocop on any touched Ruby files**

Run: `with-rvm bin/rubocop app/domains/assistant/services/centroid_classifier.rb app/domains/assistant/services/category_centroids.rb`
Expected: no offenses.

- [ ] **Step 7: Full assistant classifier suite green**

Run: `with-rvm bin/rspec spec/domains/assistant/category_classifier_spec.rb spec/domains/assistant/centroid_classifier_spec.rb spec/domains/assistant/category_centroids_spec.rb spec/domains/assistant/category_routing_eval_spec.rb`
Expected: PASS.

- [ ] **Step 8: Stage (commit only if user asks)**

```bash
git add spec/domains/assistant/centroid_classifier_spec.rb app/domains/assistant/ARCHITECTURE.md \
  app/domains/assistant/services/centroid_classifier.rb app/domains/assistant/services/category_centroids.rb
# user commits: ✅ Cover + tune + document the centroid second-chance pass
```

---

## Self-Review

**Spec coverage:**
- `example_embeddings` on `CategoryCentroids` → Task 1. ✅
- Two-pass `classify`, `centroid_classify` extraction, `nearest_example_classify`, raw-cosine thresholds → Task 2. ✅
- `Embedder::Error` → nil contract preserved → Task 2 Step 3 (rescue in `classify`). ✅
- Gate categories excluded → covered by `INTENT_CATEGORIES` (unchanged) + existing gate tests still run. ✅
- Real-embedder local-resolution cases → Task 3 Step 1. ✅
- Eval guardrail stays green + tuning loop → Task 3 Step 2. ✅
- Benchmark printing fallback split → Task 3 Steps 3–4. ✅
- ARCHITECTURE.md note → Task 3 Step 5. ✅

**Placeholder scan:** No TBD/TODO; all code shown; thresholds have concrete initial values with a defined tuning rule. ✅

**Type consistency:** `example_embeddings(category) → Array<Array<Float>>` defined in Task 1, consumed identically in Task 2's `nearest_example_classify`. `classify` return contract (symbol | `:multi` | nil) unchanged. Constant names `NEAREST_EXAMPLE_THRESHOLD`/`NEAREST_EXAMPLE_MARGIN` consistent across Tasks 2–3. ✅
