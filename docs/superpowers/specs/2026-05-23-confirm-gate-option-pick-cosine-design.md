# `ConfirmGate.option_pick?` — cosine similarity against option labels

**Date:** 2026-05-23
**Branch:** `care-connect-v3-agent`
**Touches:**
- `app/domains/assistant/services/assistant/confirm_gate.rb`
- `app/domains/assistant/services/assistant/embedder.rb` (new)
- `app/domains/assistant/services/assistant/orchestrator.rb` (add rescue + reply constant)
- `spec/domains/assistant/services/assistant/confirm_gate_spec.rb`
- `spec/domains/assistant/services/assistant/embedder_spec.rb` (new, opt-in tag)

---

## 1. Background

`ConfirmGate.option_pick?(message, options)` is the predicate the Orchestrator uses to decide whether a staff reply matches one of the structured options DispatchAgent just emitted (busy-provider menu, customer disambiguation, etc.). Today the method has a 2-arg signature but ignores `options` — it only regex-matches bare digits `"1"`–`"9"`.

That's fine when staff type "1". It breaks when they type:
- `"donnie"` (name only) — should pick the option labeled `"Donnie Greenfelder (PXX48)"`
- `"the first one"` — semantic intent, regex never sees it
- `"cancel"` — should pick the `Cancel` option

The Orchestrator at `orchestrator.rb:137` already passes `previous_message.options` to `ConfirmGate.option_pick?`. Wiring is in place; the method body needs the actual matching logic.

## 2. Goals

- Accept the `options` array (already in the signature) and use it.
- Match exactly when message equals an option's `value`.
- Match semantically when message is cosine-similar to an option's `label` (threshold ≥ 0.7).
- Preserve the legacy regex-only behavior when `options` is empty (`ConfirmGate.evaluate` still calls the method with no menu context).
- Surface embedding-infrastructure failures to staff via the Orchestrator (not a silent `false`).

## 3. Non-goals

- Refactoring the singular `ConfirmGate.option_pick(message)` (returns Integer). Out of scope per user choice — it stays regex-only.
- Caching label embeddings across turns. Per-turn computation only (~400ms added latency for a 3-option menu — acceptable).
- Changing the embedding model (`intfloat/multilingual-e5-large`). Reuse the existing `VectorEmbedding::Model` choice.
- Updating `ConfirmGate.evaluate` to fetch options internally. It keeps its current empty-options behavior (regex fallback).
- Persisting/serving embeddings via pgvector. This is in-memory only — vectors live for one method call.

## 4. Design

### 4.1 Locked decisions

| # | Area | Choice |
|---|---|---|
| A | Match algorithm | Exact value (fast path) → cosine similarity on labels (threshold) |
| B | Threshold | `COSINE_THRESHOLD = 0.7` as a constant on `ConfirmGate` |
| C | Embedding source | New `Assistant::Embedder` thin wrapper around `VectorEmbedding::Model.embed`; model is `intfloat/multilingual-e5-large` (1024-dim); no caching |
| D | Empty-options behavior | Legacy `OPTION_PICK` regex fallback when `options.empty?` |
| E | Strict matching | "5" against options [v=1, v=2, v=3] returns false (5 isn't a valid pick) |
| F | Singular `option_pick` | Unchanged (regex-only, returns Integer) |
| G | Error surfacing | `Assistant::Embedder::Error` bubbles up; `Orchestrator#run_pipeline` rescues → broadcast `INVALID_ANSWER_REPLY`, leave dispatch chat open |
| H | Test strategy | Pure `cosine` math test + stubbed `Embedder` for ConfirmGate; opt-in `:embedder`-tagged integration smoke test that exercises the real model |

### 4.2 `Assistant::Embedder` (new)

`app/domains/assistant/services/assistant/embedder.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  # Thin wrapper around the existing `VectorEmbedding::Model` embedder so the
  # Assistant domain can request an embedding for arbitrary text without
  # reaching into the shared concern.
  #
  # Wraps any underlying inference error in `Assistant::Embedder::Error` so
  # callers can rescue a single domain-scoped exception class.
  module Embedder
    module_function

    Error = Class.new(StandardError)

    def call(text)
      VectorEmbedding::Model.embed(text.to_s)
    rescue StandardError => e
      raise Error, "Embedder failed for text=#{text.to_s.truncate(80).inspect}: #{e.message}"
    end
  end
end
```

Notes:
- `VectorEmbedding::Model.embed(input)` returns an Array of Floats (1024 floats for the current model).
- The wrap exists for the Error class and the truncate-in-message; no behavior change otherwise.
- No memoization here — repeated calls hit `VectorEmbedding::Model.model` which is memoized at the model level, so subsequent calls only pay inference cost (not model-load cost).

### 4.3 Refactored `ConfirmGate.option_pick?`

`app/domains/assistant/services/assistant/confirm_gate.rb`:

```ruby
module Assistant
  module ConfirmGate
    module_function

    AFFIRMATIVE      = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i
    NEGATIVE         = /\A\s*(no|n|cancel|stop|wait|don't|huwag|hindi)\s*[.!]?\s*\z/i
    CONFIRM_REQUEST  = %r{\b(confirm\??|yes/no|y/n|proceed\??|shall i|should i)\b}i
    OPTION_PICK      = /\A\s*\(?([1-9])\)?\s*[.!]?\s*\z/
    OPTION_REQUEST   = /^\s*\(\d+\)\s+\S/
    COSINE_THRESHOLD = 0.7

    def affirmative?(message)
      message.to_s.match?(AFFIRMATIVE)
    end

    def negative?(message)
      message.to_s.match?(NEGATIVE)
    end

    def confirmation_request?(text)
      CONFIRM_REQUEST.match?(text.to_s) || OPTION_REQUEST.match?(text.to_s)
    end

    # Returns true when `message` picks one of the supplied `options`.
    #
    # Order of checks (fast → slow):
    #   1. If `options` is empty → legacy `OPTION_PICK` regex fallback (bare digit).
    #   2. Exact value match — message.strip equals any option's value.
    #   3. Cosine similarity ≥ COSINE_THRESHOLD against any option's label
    #      (via Assistant::Embedder).
    #
    # Strict semantics when `options` is non-empty: a message like "5" against
    # options whose values are %w[1 2 3] returns false (5 isn't a valid pick).
    #
    # Raises Assistant::Embedder::Error if the embedding model fails.
    def option_pick?(message, options = [])
      msg = message.to_s.strip
      opts = Array(options)

      return OPTION_PICK.match?(msg) if opts.empty?

      return true if opts.any? { |o| option_value(o) == msg }

      cosine_match?(msg, opts.map { |o| option_label(o) }, threshold: COSINE_THRESHOLD)
    end

    def option_pick(message)
      m = OPTION_PICK.match(message.to_s)
      m && m[1].to_i
    end

    def evaluate(chat, user_message)
      return :closed unless pending_signal?(chat)
      return :open if affirmative?(user_message) || option_pick?(user_message)

      :closed
    end

    def pending_signal?(chat)
      legacy = chat.ai_session.is_a?(Hash) && chat.ai_session["pending_action"].present?
      legacy || SessionStore.pending?(chat)
    end

    # --- private helpers ---

    def option_value(opt)
      return "" unless opt.is_a?(Hash)
      (opt[:value] || opt["value"]).to_s
    end

    def option_label(opt)
      return "" unless opt.is_a?(Hash)
      (opt[:label] || opt["label"]).to_s
    end

    def cosine_match?(msg, labels, threshold:)
      return false if labels.empty? || msg.empty?

      msg_vec    = Assistant::Embedder.call(msg)
      label_vecs = labels.map { |l| Assistant::Embedder.call(l) }
      label_vecs.any? { |lv| cosine(msg_vec, lv) >= threshold }
    end

    def cosine(a, b)
      return 0.0 if a.nil? || b.nil? || a.empty? || b.empty? || a.size != b.size

      dot = a.zip(b).sum { |x, y| x * y }
      na  = Math.sqrt(a.sum { |x| x * x })
      nb  = Math.sqrt(b.sum { |x| x * x })
      return 0.0 if na.zero? || nb.zero?

      dot / (na * nb)
    end

    private_class_method :option_value, :option_label, :cosine_match?, :cosine
  end
end
```

Key points:
- The 2-arg signature `option_pick?(message, options = [])` matches the existing caller in `orchestrator.rb:137`.
- `ConfirmGate.evaluate` still calls `option_pick?(user_message)` (1 arg) → falls into the regex-only branch (no menu context known). Unchanged behavior for the write-safety gate.
- `cosine_match?` calls `Assistant::Embedder.call` for each text. Failures raise `Embedder::Error` which propagates up to the caller.
- Strict matching: if `options` is non-empty, the regex fallback is skipped entirely. A message must match a value or be semantically similar to a label.

### 4.4 `Orchestrator` error rescue

Add a constant and a rescue branch in `Orchestrator#run_pipeline`.

```ruby
# In Assistant::Orchestrator (constants section near NEGATIVE_REPLY etc.)
INVALID_ANSWER_REPLY = "I couldn't make sense of that reply — could you rephrase or pick one of the options I showed?"
```

The rescue lives in `run_pipeline`. The simplest shape: wrap the entire pipeline body in `rescue Assistant::Embedder::Error`. The dispatch chat is NOT closed — staff can retry the same flow.

```ruby
def run_pipeline(chat:, message:)
  # ... existing logic ...
rescue Assistant::Embedder::Error => e
  Rails.logger.error("[Orchestrator] Embedder failure: #{e.message}")
  chat.add_message(role: :assistant, content: INVALID_ANSWER_REPLY)
end
```

Read the current `orchestrator.rb` for the exact placement — `run_pipeline` is a private method called from inside `ActiveRecord::Base.transaction { ... }` in `#call`. The rescue can live on either method; placing it on `run_pipeline` keeps the transaction scope intact (the rescue inside the block means the transaction commits the broadcast message rather than rolling back).

### 4.5 Strict mode rationale

When `options` is non-empty, `option_pick?` does NOT consult the legacy `OPTION_PICK` regex. Concretely:

- options = `[{value: "1"}, {value: "2"}, {value: "3"}]`, message = `"5"` → returns false.
- options = `[]`, message = `"5"` → returns true (regex matches bare digit).

The first case opens a hole today — current implementation returns true for any bare digit regardless of menu context, which would let an out-of-range pick like "5" open the safety gate. The strict refactor closes that hole.

## 5. Testing

### 5.1 `ConfirmGate` specs (`spec/domains/assistant/services/assistant/confirm_gate_spec.rb`)

Add a new describe block. Stub `Assistant::Embedder.call` to return deterministic vectors so tests are fast and don't load the model.

```ruby
RSpec.describe Assistant::ConfirmGate do
  describe ".option_pick?" do
    context "with an empty options array" do
      it "matches a bare digit via the legacy regex" do
        expect(described_class.option_pick?("1", [])).to be true
        expect(described_class.option_pick?(" 2 ", [])).to be true
      end

      it "does not match non-digit text" do
        expect(described_class.option_pick?("donnie", [])).to be false
        expect(described_class.option_pick?("hello", [])).to be false
      end
    end

    context "with a populated options array" do
      let(:options) do
        [
          {"label" => "Donnie Greenfelder (PXX48)", "value" => "1"},
          {"label" => "Peggy Fadel (PY3ZE)",        "value" => "2"},
          {"label" => "Cancel",                      "value" => "3"}
        ]
      end

      it "matches exactly on a value (fast path; embedder is NOT called)" do
        expect(Assistant::Embedder).not_to receive(:call)

        expect(described_class.option_pick?("1", options)).to be true
        expect(described_class.option_pick?(" 2 ", options)).to be true
      end

      it "returns false for an out-of-range bare digit (strict — no legacy regex)" do
        # Stub embedder so we don't hit the model — they should all return below threshold.
        allow(Assistant::Embedder).to receive(:call).and_return([1.0, 0.0])

        expect(described_class.option_pick?("5", options)).to be false
      end

      it "matches when message embedding is cosine-similar (≥ 0.7) to a label" do
        # "donnie" should be similar to the Donnie label, dissimilar to others.
        allow(Assistant::Embedder).to receive(:call).with("donnie").and_return([1.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Donnie Greenfelder (PXX48)").and_return([0.9, 0.1])
        allow(Assistant::Embedder).to receive(:call).with("Peggy Fadel (PY3ZE)").and_return([0.1, 0.9])
        allow(Assistant::Embedder).to receive(:call).with("Cancel").and_return([0.0, 1.0])

        expect(described_class.option_pick?("donnie", options)).to be true
      end

      it "returns false when no label is similar enough (below 0.7)" do
        allow(Assistant::Embedder).to receive(:call).with("xyz").and_return([1.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with(an_instance_of(String)).and_return([0.3, 0.7])
        # All label vectors are orthogonal-ish to "xyz" → cosine well below 0.7.
        allow(Assistant::Embedder).to receive(:call).with("Donnie Greenfelder (PXX48)").and_return([0.0, 1.0])
        allow(Assistant::Embedder).to receive(:call).with("Peggy Fadel (PY3ZE)").and_return([0.0, 1.0])
        allow(Assistant::Embedder).to receive(:call).with("Cancel").and_return([0.0, 1.0])

        expect(described_class.option_pick?("xyz", options)).to be false
      end

      it "raises Assistant::Embedder::Error when the embedder fails" do
        allow(Assistant::Embedder).to receive(:call).and_raise(Assistant::Embedder::Error, "model down")

        expect {
          described_class.option_pick?("donnie", options)
        }.to raise_error(Assistant::Embedder::Error, /model down/)
      end
    end
  end

  describe ".cosine (private)" do
    it "returns 1.0 for identical vectors" do
      expect(described_class.send(:cosine, [1.0, 0.0], [1.0, 0.0])).to eq(1.0)
    end

    it "returns 0.0 for orthogonal vectors" do
      expect(described_class.send(:cosine, [1.0, 0.0], [0.0, 1.0])).to eq(0.0)
    end

    it "returns 0.0 for zero vectors" do
      expect(described_class.send(:cosine, [0.0, 0.0], [1.0, 1.0])).to eq(0.0)
    end

    it "returns 0.0 for mismatched dimensions" do
      expect(described_class.send(:cosine, [1.0, 0.0], [1.0, 0.0, 0.0])).to eq(0.0)
    end
  end
end
```

### 5.2 `Assistant::Embedder` smoke test (`spec/domains/assistant/services/assistant/embedder_spec.rb`)

Opt-in via `:embedder` tag because real model inference is ~200ms per call.

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Embedder, :embedder do
  describe ".call" do
    it "returns a numeric float vector of the model's dimensionality" do
      vec = described_class.call("queue Donnie")

      expect(vec).to be_an(Array)
      expect(vec).not_to be_empty
      expect(vec.first).to be_a(Float)
      expect(vec.size).to eq(1024)  # intfloat/multilingual-e5-large is 1024-dim
    end

    it "produces a higher cosine similarity for semantically related text than unrelated text" do
      donnie       = described_class.call("Donnie")
      donnie_full  = described_class.call("Donnie Greenfelder (PXX48)")
      unrelated    = described_class.call("cancel the order")

      related_sim   = Assistant::ConfirmGate.send(:cosine, donnie, donnie_full)
      unrelated_sim = Assistant::ConfirmGate.send(:cosine, donnie, unrelated)

      expect(related_sim).to be > 0.5
      expect(related_sim).to be > unrelated_sim
    end
  end
end
```

The default suite excludes the tag via:

```ruby
# spec/spec_helper.rb (or rails_helper.rb — wherever filter config lives)
config.filter_run_excluding :embedder unless ENV["RUN_EMBEDDER_TESTS"]
```

Verify the project doesn't already have such a filter pattern; align with whatever exists. The intent is: don't run by default, opt-in via env var or `--tag embedder`.

### 5.3 Orchestrator error-path spec

Add a new describe block to `spec/domains/assistant/orchestrator_flows_spec.rb` (or a more targeted orchestrator spec if appropriate). No cassette needed — stubs the embedder failure.

```ruby
  describe "Orchestrator embedder failure path" do
    it "broadcasts INVALID_ANSWER_REPLY and leaves dispatch open when option_pick? raises Embedder::Error" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:customer_ops)
      allow(Assistant::ConfirmGate).to receive(:option_pick?).and_raise(Assistant::Embedder::Error, "model failed")

      # Stage an open dispatch chat with prior options so the embedder path is taken.
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
      dispatch.assistant_messages.create!(
        role: :assistant,
        content_raw: {"options" => [{"label" => "X", "value" => "1"}]}.to_json
      )

      Assistant::Orchestrator.call(chat: chat, message: "donnie")

      reply = chat.reload.assistant_messages.where(role: "assistant").last.content
      expect(reply).to eq(Assistant::Orchestrator::INVALID_ANSWER_REPLY)

      # Dispatch chat is NOT closed — staff can retry.
      expect(chat.children.status_open.where(agent: "Assistant::DispatchAgent").count).to eq(1)
    end
  end
```

> Note: the spec stubs `ConfirmGate.option_pick?` directly to raise. That gets us coverage of the rescue branch without needing to construct a scenario that genuinely fails the model. If the message persistence shape (`content_raw` as JSON string vs Hash) differs from what the orchestrator reads, adjust during implementation — the goal is to assert the rescue catches and the broadcast happens.

## 6. Rollout

Single PR.

- `Assistant::Embedder` is a brand-new file; safe to add.
- `ConfirmGate.option_pick?` body changes, but the signature was already 2-arg (default `options = []`). No caller signature changes needed.
- `Orchestrator#run_pipeline` gains a `rescue` clause + a new constant. Existing tests should pass unchanged because the rescue only fires on `Embedder::Error`, which existing flows never raise.

## 7. Open questions (resolve during implementation)

- **`:embedder` tag filter** — does `spec/rails_helper.rb` already have a `filter_run_excluding` pattern we should align with? Confirm before adding the smoke test. If not, propose adding the filter alongside the new spec.
- **`content_raw` vs `content` for dispatch messages** — the existing `previous_message.options` accessor (referenced at `orchestrator.rb:137`) implies an `Assistant::Message#options` method exists. Read that method to confirm it reads from `content_raw["options"]` (string-keyed JSONB) — this drives whether the §5.3 spec setup is correct.
- **`VectorEmbedding::Model.embed` return type** — assumed to be a flat Array of Float. Verify by inspecting one call (e.g. `Rails.runner 'puts VectorEmbedding::Model.embed("hello").class'`). If it returns a Tensor or NArray instead, `cosine` math needs adjustment.

## 8. Out of scope

- Caching embeddings on the dispatch chat record. Future optimization; per-turn cost is acceptable now.
- A streaming/async embedder. Synchronous calls match the existing `VectorEmbedding` model usage.
- Replacing the model. `intfloat/multilingual-e5-large` is the existing project choice; consistent with other VectorEmbedding consumers.
- Migrating the singular `option_pick(message)` to take options. Out of scope per user choice.
- Exposing options to the parent chat's broadcast UI. Tracked separately in the prior options-field spec.
