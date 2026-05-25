# Centroid-First Category Classifier Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the always-LLM `CategoryClassifier` with a centroid-first approach that classifies locally using cosine similarity against cached per-category embeddings, falling back to the Mistral LLM only when confidence is insufficient.

**Architecture:** Two new classes are introduced behind the existing `CategoryClassifier` public interface — `CategoryCentroids` owns the example phrases and centroid computation/caching, and `CentroidClassifier` owns the cosine-similarity logic and confidence thresholds. `CategoryClassifier.classify` tries `CentroidClassifier` first; a `nil` result triggers the existing Mistral path. Multi-intent is detected geometrically: when two or more categories independently clear `CONFIDENCE_THRESHOLD`, the result is `:multi` without an LLM call.

**Tech Stack:** Ruby, `VectorEmbedding::Model` / `Assistant::Embedder` (local `informers` model, already in use), RubyLLM + Mistral Small (existing fallback).

---

## File Map

| Action | Path | Responsibility |
|--------|------|---------------|
| Create | `app/domains/assistant/services/category_centroids.rb` | Example phrase corpus + centroid computation + memoization |
| Create | `app/domains/assistant/services/centroid_classifier.rb` | Cosine similarity, threshold logic, multi-intent detection |
| Modify | `app/domains/assistant/services/category_classifier.rb` | Try centroid → fallback to LLM |
| Create | `spec/domains/assistant/category_centroids_spec.rb` | Unit tests for corpus keys and centroid shape |
| Create | `spec/domains/assistant/centroid_classifier_spec.rb` | Unit tests for classification logic (stubs Embedder) |
| Modify | `spec/domains/assistant/category_classifier_spec.rb` | Add hybrid-path tests (centroid hit + centroid miss + LLM fallback) |

---

## Task 1: `CategoryCentroids` — example corpus and centroid builder

**Files:**
- Create: `app/domains/assistant/services/category_centroids.rb`
- Create: `spec/domains/assistant/category_centroids_spec.rb`

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/assistant/category_centroids_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::CategoryCentroids do
  describe "EXAMPLES" do
    it "defines examples for the four embeddable categories" do
      expect(described_class::EXAMPLES.keys).to contain_exactly(
        :customer_ops, :session_ops, :report, :meta
      )
    end

    it "has at least 5 examples per category" do
      described_class::EXAMPLES.each do |category, examples|
        expect(examples.size).to be >= 5, "#{category} needs at least 5 examples"
      end
    end
  end

  describe ".for" do
    before do
      # Stub Embedder so the spec does not require the local ML model
      allow(Assistant::Embedder).to receive(:call) do |text|
        # Deterministic fake vector based on text hash
        seed = text.hash.abs
        Array.new(10) { |i| ((seed + i) % 100) / 100.0 }
      end
    end

    it "returns an array (centroid vector) for a known category" do
      centroid = described_class.for(:customer_ops)
      expect(centroid).to be_an(Array)
      expect(centroid).not_to be_empty
    end

    it "memoizes — returns the same object on repeated calls" do
      described_class.instance_variable_set(:@centroids, nil)
      first  = described_class.for(:report)
      second = described_class.for(:report)
      expect(first).to equal(second)
    end
  end
end
```

- [ ] **Step 2: Run to confirm it fails**

```bash
~/bin/with-rvm bin/rspec spec/domains/assistant/category_centroids_spec.rb
```

Expected: `NameError: uninitialized constant Assistant::CategoryCentroids`

- [ ] **Step 3: Implement `CategoryCentroids`**

```ruby
# app/domains/assistant/services/category_centroids.rb
# frozen_string_literal: true

module Assistant
  module CategoryCentroids
    # Embeddable categories only. :multi is detected algorithmically;
    # :out_of_scope has no centroid — it is the LLM-fallback result.
    EXAMPLES = {
      customer_ops: [
        "add John Smith",
        "create a new customer",
        "find Bob",
        "search for Alice",
        "update Alice's phone number",
        "edit customer Maria",
        "look up customer John",
        "register new patient",
        "new customer",
        "customer details"
      ].freeze,
      session_ops: [
        "walk-in John with Alice",
        "queue Carl",
        "add patient to queue",
        "who's waiting",
        "show waiting list",
        "start session",
        "begin session for John",
        "finish session S-ABC",
        "end session",
        "complete session",
        "who is in session",
        "add hair gel to order",
        "add product to order O-ABC",
        "which providers are available",
        "list available providers"
      ].freeze,
      report: [
        "report",
        "daily report",
        "status update",
        "how's today going",
        "give me today's stats",
        "summary",
        "today's overview",
        "dashboard",
        "what happened today",
        "how many customers today",
        "give me a report",
        "show dashboard"
      ].freeze,
      meta: [
        "what can you do",
        "help",
        "what are your capabilities",
        "how do you work",
        "what can I ask you",
        "what do you support",
        "what are your features",
        "what commands do you have"
      ].freeze
    }.freeze

    module_function

    def for(category)
      centroids[category] ||= compute_centroid(EXAMPLES.fetch(category))
    end

    def preload!
      EXAMPLES.each_key { |category| self.for(category) }
    end

    def centroids
      @centroids ||= {}
    end

    def compute_centroid(examples)
      embeddings = examples.map { |e| Embedder.call(e) }
      dimension  = embeddings.first.size
      sum        = Array.new(dimension, 0.0)
      embeddings.each { |emb| emb.each_with_index { |v, i| sum[i] += v } }
      normalize(sum.map { |v| v / embeddings.size })
    end

    def normalize(vector)
      magnitude = Math.sqrt(vector.sum { |v| v**2 })
      return vector if magnitude.zero?

      vector.map { |v| v / magnitude }
    end
  end
end
```

- [ ] **Step 4: Run the spec and confirm it passes**

```bash
~/bin/with-rvm bin/rspec spec/domains/assistant/category_centroids_spec.rb
```

Expected: `3 examples, 0 failures`

- [ ] **Step 5: Run rubocop on the new files**

```bash
~/bin/with-rvm bundle exec rubocop app/domains/assistant/services/category_centroids.rb spec/domains/assistant/category_centroids_spec.rb --autocorrect
```

---

## Task 2: `CentroidClassifier` — cosine similarity + confidence + multi-intent

**Files:**
- Create: `app/domains/assistant/services/centroid_classifier.rb`
- Create: `spec/domains/assistant/centroid_classifier_spec.rb`

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/assistant/centroid_classifier_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::CentroidClassifier do
  # Helper: build a unit vector of given dimension pointing mostly in one direction.
  def unit_vec(size, hot_index, value: 0.9)
    Array.new(size, 0.05).tap { |v| v[hot_index] = value }
  end

  let(:dim) { 10 }

  before do
    # Each category gets a centroid pointing in a distinct direction
    category_vecs = {
      customer_ops: unit_vec(dim, 0),
      session_ops:  unit_vec(dim, 1),
      report:       unit_vec(dim, 2),
      meta:         unit_vec(dim, 3)
    }
    allow(Assistant::CategoryCentroids).to receive(:for) { |cat| category_vecs[cat] }
  end

  describe ".classify" do
    context "when message embedding is close to one centroid" do
      it "returns that category" do
        allow(Assistant::Embedder).to receive(:call).and_return(unit_vec(dim, 0))
        expect(described_class.classify("find Bob")).to eq(:customer_ops)
      end
    end

    context "when message embedding is close to two centroids simultaneously" do
      it "returns :multi" do
        # High similarity to both customer_ops (index 0) and session_ops (index 1)
        multi_vec = Array.new(dim, 0.05).tap { |v| v[0] = 0.85; v[1] = 0.85 }
        allow(Assistant::Embedder).to receive(:call).and_return(multi_vec)
        expect(described_class.classify("add John and queue him")).to eq(:multi)
      end
    end

    context "when no centroid clears the confidence threshold" do
      it "returns nil so the caller falls back to LLM" do
        # All dimensions equally low → low similarity to every centroid
        flat_vec = Array.new(dim, 0.1)
        allow(Assistant::Embedder).to receive(:call).and_return(flat_vec)
        expect(described_class.classify("delete all records")).to be_nil
      end
    end

    context "when Embedder raises" do
      it "returns nil" do
        allow(Assistant::Embedder).to receive(:call).and_raise(Assistant::Embedder::Error, "boom")
        expect(described_class.classify("anything")).to be_nil
      end
    end
  end
end
```

- [ ] **Step 2: Run to confirm it fails**

```bash
~/bin/with-rvm bin/rspec spec/domains/assistant/centroid_classifier_spec.rb
```

Expected: `NameError: uninitialized constant Assistant::CentroidClassifier`

- [ ] **Step 3: Implement `CentroidClassifier`**

```ruby
# app/domains/assistant/services/centroid_classifier.rb
# frozen_string_literal: true

module Assistant
  class CentroidClassifier
    CONFIDENCE_THRESHOLD = 0.72
    MARGIN_THRESHOLD     = 0.08

    # Returns a category symbol, :multi, or nil.
    # nil means "not confident — caller should fall back to LLM".
    def self.classify(message)
      embedding = Embedder.call(message)
      scores    = CategoryCentroids::EXAMPLES.keys.index_with do |category|
        cosine_similarity(embedding, CategoryCentroids.for(category))
      end

      sorted = scores.sort_by { |_, v| -v }
      above  = sorted.select { |_, score| score >= CONFIDENCE_THRESHOLD }
      return :multi if above.size >= 2

      top_category, top_score = sorted[0]
      _, second_score         = sorted[1] || [nil, 0.0]
      margin                  = top_score - second_score.to_f

      return top_category if top_score >= CONFIDENCE_THRESHOLD && margin >= MARGIN_THRESHOLD

      nil
    rescue Embedder::Error
      nil
    end

    def self.cosine_similarity(vec_a, vec_b)
      dot       = vec_a.zip(vec_b).sum { |x, y| x * y }
      magnitude = Math.sqrt(vec_a.sum { |x| x**2 }) * Math.sqrt(vec_b.sum { |x| x**2 })
      magnitude.zero? ? 0.0 : dot / magnitude
    end
    private_class_method :cosine_similarity
  end
end
```

- [ ] **Step 4: Run the spec and confirm it passes**

```bash
~/bin/with-rvm bin/rspec spec/domains/assistant/centroid_classifier_spec.rb
```

Expected: `4 examples, 0 failures`

- [ ] **Step 5: Run rubocop on the new files**

```bash
~/bin/with-rvm bundle exec rubocop app/domains/assistant/services/centroid_classifier.rb spec/domains/assistant/centroid_classifier_spec.rb --autocorrect
```

---

## Task 3: Wire the hybrid into `CategoryClassifier`

**Files:**
- Modify: `app/domains/assistant/services/category_classifier.rb`
- Modify: `spec/domains/assistant/category_classifier_spec.rb`

- [ ] **Step 1: Add failing tests for hybrid behavior**

Add these examples to `spec/domains/assistant/category_classifier_spec.rb`, inside the top-level `RSpec.describe` block but outside the `:mistral`-tagged describe:

```ruby
# Add after the existing `describe "CATEGORIES"` block, at the top-level describe scope.

describe ".classify — hybrid routing" do
  context "when CentroidClassifier is confident" do
    it "returns the centroid result without calling Mistral" do
      allow(Assistant::CentroidClassifier).to receive(:classify).with("find Bob").and_return(:customer_ops)
      expect(RubyLLM).not_to receive(:chat)
      expect(described_class.classify("find Bob")).to eq(:customer_ops)
    end

    it "returns :multi when centroid detects multi-intent" do
      allow(Assistant::CentroidClassifier).to receive(:classify).and_return(:multi)
      expect(RubyLLM).not_to receive(:chat)
      expect(described_class.classify("add John and queue him")).to eq(:multi)
    end
  end

  context "when CentroidClassifier returns nil" do
    it "falls back to the LLM classifier" do
      allow(Assistant::CentroidClassifier).to receive(:classify).and_return(nil)
      allow(RubyLLM).to receive(:chat).and_return(
        double(with_instructions: double(with_schema: double(ask: double(content: { "category" => "out_of_scope" }))))
      )
      expect(described_class.classify("delete everything")).to eq(:out_of_scope)
    end
  end
end
```

- [ ] **Step 2: Run to confirm new examples fail**

```bash
~/bin/with-rvm bin/rspec spec/domains/assistant/category_classifier_spec.rb -e "hybrid routing"
```

Expected: failures (CentroidClassifier not yet wired)

- [ ] **Step 3: Update `CategoryClassifier` to try centroid first**

Replace the current `classify` and its private helpers with:

```ruby
# frozen_string_literal: true

module Assistant
  class CategoryClassifier
    CATEGORIES = %i[customer_ops session_ops report multi meta out_of_scope].freeze

    SYSTEM_PROMPT = <<~PROMPT
      Classify the user's request into ONE category:

      - customer_ops:  Create / update / find customers.
                       Examples: "add John", "update Alice's phone", "find Bob"
      - session_ops:   Walk-in sessions, queue, providers, services, finishing,
                       adding items/products to in-progress orders.
                       Examples: "walk-in John with Alice", "finish S-ABC",
                                 "queue Carl", "who's waiting?",
                                 "add hair gel x2 to order O-ABC"
      - report:        Operational status, summary, "how's today going", stats,
                       daily report, dashboard. Read-only — never writes.
                       Examples: "report", "status update", "how's today going",
                                 "give me today's stats", "summary"
      - multi:         Spans both customer_ops AND session_ops AND/OR report.
                       Examples: "add John and queue him",
                                 "create Bob and give me today's stats"
      - meta:          Questions about the assistant itself — capabilities, help,
                       what it can do, how it works.
                       Examples: "what can you do?", "help", "what are your capabilities?"
      - out_of_scope:  Delete, payment capture, export, refund, anything else.

      Return ONLY the category via structured output.
    PROMPT

    class Schema < RubyLLM::Schema
      string :category, enum: CATEGORIES.map(&:to_s)
    end

    def self.classify(message)
      centroid_result = CentroidClassifier.classify(message)
      return centroid_result if centroid_result

      llm_classify(message)
    end

    def self.llm_classify(message)
      response = RubyLLM
        .chat(model: "mistral-small-latest", provider: :mistral, assume_model_exists: true)
        .with_instructions(SYSTEM_PROMPT)
        .with_schema(Schema)
        .ask(message)

      raw      = extract_category(response.content)
      category = raw.to_s.to_sym
      CATEGORIES.include?(category) ? category : :out_of_scope
    rescue => e
      Rails.logger.warn("[Assistant::CategoryClassifier] #{e.class}: #{e.message}")
      :out_of_scope
    end
    private_class_method :llm_classify

    def self.extract_category(content)
      case content
      when Hash
        content[:category] || content["category"]
      when String
        JSON.parse(content)["category"]
      end
    end
    private_class_method :extract_category
  end
end
```

- [ ] **Step 4: Run the hybrid routing specs**

```bash
~/bin/with-rvm bin/rspec spec/domains/assistant/category_classifier_spec.rb -e "hybrid routing"
```

Expected: `3 examples, 0 failures`

- [ ] **Step 5: Run the full classifier spec suite (excluding VCR cassettes)**

```bash
~/bin/with-rvm bin/rspec spec/domains/assistant/category_classifier_spec.rb --tag "~mistral"
```

Expected: all pass

- [ ] **Step 6: Run rubocop on the modified file**

```bash
~/bin/with-rvm bundle exec rubocop app/domains/assistant/services/category_classifier.rb --autocorrect
```

---

## Task 4: Preload centroids at boot (optional warmup)

Centroid computation calls the local ML model once per category on first classify. On a warm server this is a one-time ~200 ms cost. Preloading at boot amortizes it before any request hits.

**Files:**
- Modify: `config/initializers/` — add a new initializer

- [ ] **Step 1: Create the initializer**

```ruby
# config/initializers/assistant_centroids.rb
# frozen_string_literal: true

Rails.application.config.after_initialize do
  next if Rails.env.test?

  Rails.logger.info("[Assistant] Preloading category centroids…")
  Assistant::CategoryCentroids.preload!
  Rails.logger.info("[Assistant] Category centroids ready.")
end
```

- [ ] **Step 2: Verify the server starts without error**

```bash
~/bin/with-rvm bin/rails runner "puts 'boot ok'"
```

Expected: `boot ok` with no exceptions

- [ ] **Step 3: Run rubocop**

```bash
~/bin/with-rvm bundle exec rubocop config/initializers/assistant_centroids.rb --autocorrect
```

---

## Task 5: Full regression — orchestrator + all assistant specs

- [ ] **Step 1: Run the full assistant spec suite**

```bash
~/bin/with-rvm bin/rspec spec/domains/assistant/ --tag "~mistral" --tag "~deepseek" --format progress
```

Expected: all non-LLM specs green

- [ ] **Step 2: Run the orchestrator spec**

```bash
~/bin/with-rvm bin/rspec spec/domains/assistant/orchestrator_spec.rb spec/domains/assistant/orchestrator_flows_spec.rb --tag "~mistral" --tag "~deepseek"
```

Expected: all pass

---

## Notes on threshold tuning

`CentroidClassifier::CONFIDENCE_THRESHOLD = 0.72` and `MARGIN_THRESHOLD = 0.08` are inherited from v2's `MiniLM-L6-v2` era. The codebase now uses `intfloat/multilingual-e5-large`, which produces different cosine similarity distributions. After this lands, run a sample of real production messages through `CentroidClassifier.classify` with logging and check:

- How often it returns `nil` (falls through to LLM) for in-scope messages
- Whether any out-of-scope messages accidentally clear the threshold

Adjust `CONFIDENCE_THRESHOLD` up if there are false positives, down if legitimate messages are falling through to LLM unnecessarily.
