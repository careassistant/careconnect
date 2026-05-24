# `ConfirmGate.option_pick?` Cosine Similarity Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Refactor `ConfirmGate.option_pick?(message, options)` to actually use the options array — match exactly on `value` or by cosine similarity ≥ 0.7 on `label` via a new `Assistant::Embedder` wrapper, and surface embedding failures to staff via the Orchestrator.

**Architecture:** A new thin `Assistant::Embedder` module delegates to the existing `VectorEmbedding::Model.embed` infrastructure (informers + `intfloat/multilingual-e5-large`). `ConfirmGate.option_pick?` checks exact value match first (fast path), then computes cosine similarity between the message embedding and each option label embedding. Failures bubble up as `Embedder::Error` for `Orchestrator#run_pipeline` to rescue and broadcast `INVALID_ANSWER_REPLY` while keeping the dispatch chat open for retry.

**Tech Stack:** Rails 8, `informers` gem (already in Gemfile via `VectorEmbedding`), RSpec with VCR + tag-filter for the opt-in `:embedder` integration smoke test.

**Spec:** `docs/superpowers/specs/2026-05-23-confirm-gate-option-pick-cosine-design.md`

---

## File map

| Path | Action | Responsibility |
|---|---|---|
| `app/domains/assistant/services/assistant/embedder.rb` | **create** | Thin wrapper around `VectorEmbedding::Model.embed`; defines `Assistant::Embedder::Error`. |
| `app/domains/assistant/services/assistant/confirm_gate.rb` | modify | Refactor `option_pick?`; add `COSINE_THRESHOLD` constant + private helpers. |
| `app/domains/assistant/services/assistant/orchestrator.rb` | modify | Add `INVALID_ANSWER_REPLY` constant + `rescue Assistant::Embedder::Error` in `run_pipeline`. |
| `spec/domains/assistant/services/assistant/embedder_spec.rb` | **create** | Opt-in `:embedder`-tagged smoke test for the real model. |
| `spec/domains/assistant/services/assistant/confirm_gate_spec.rb` | modify (or create if missing) | Pure-math tests for `cosine` + stubbed-Embedder tests for `option_pick?`. |
| `spec/spec_helper.rb` | modify | Add `filter_run_excluding embedder: true unless ENV["RUN_EMBEDDER_TESTS"]`. |
| `spec/domains/assistant/orchestrator_flows_spec.rb` | modify | Add e2e example for the Embedder failure → INVALID_ANSWER_REPLY path. |

---

## Conventions

- **Ruby commands:** always prefix with `with-rvm`.
- **Tests:** RSpec; tenant `acme-test-01` auto-active.
- **Commit style:** gitmoji prefix (✨ feature, ♻️ refactor, 🐛 fix, ✅ tests). No `Co-Authored-By` line.
- **Commit policy:** Session-level commit permission granted by user. RUN `git commit` after staging.
- **Rubocop:** `with-rvm bin/rubocop <changed files>` after each implementation step.

---

## Task 1: Add `:embedder` tag filter to `spec_helper.rb`

**Files:**
- Modify: `spec/spec_helper.rb`

Smoke tests in Task 2 use the `:embedder` tag. The default suite must skip them to keep CI fast. Add the filter first so subsequent tasks' specs run cleanly.

- [ ] **Step 1: Add the filter**

Open `spec/spec_helper.rb`. Find the `RSpec.configure do |config|` block (around line 1). Inside that block, before the closing `end`, add:

```ruby
  # Opt-in integration tests that hit real ML models. Off by default; enable via:
  #   RUN_EMBEDDER_TESTS=1 bundle exec rspec --tag embedder
  config.filter_run_excluding embedder: true unless ENV["RUN_EMBEDDER_TESTS"]
```

- [ ] **Step 2: Verify the filter doesn't break the default suite**

```bash
with-rvm bundle exec rspec spec/spec_helper.rb -e "nonexistent_test_name" 2>&1 | tail -3
```

Expected: `0 examples, 0 failures` (or similar — the suite loads spec_helper without crashing).

If you see a syntax error in spec_helper.rb, fix it before proceeding.

- [ ] **Step 3: Rubocop**

```bash
with-rvm bin/rubocop spec/spec_helper.rb
```

- [ ] **Step 4: Commit**

```bash
git add spec/spec_helper.rb
git commit -m "✅ spec_helper: add opt-in :embedder tag filter"
```

---

## Task 2: Add `Assistant::Embedder` + smoke spec

**Files:**
- Create: `app/domains/assistant/services/assistant/embedder.rb`
- Create: `spec/domains/assistant/services/assistant/embedder_spec.rb`

`Assistant::Embedder.call(text)` delegates to `VectorEmbedding::Model.embed` and wraps any failure in `Assistant::Embedder::Error`. The smoke spec verifies vector shape + semantic-similarity property end-to-end (real model inference, opt-in).

- [ ] **Step 1: Create the Embedder module**

Create `app/domains/assistant/services/assistant/embedder.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  # Thin wrapper around the existing `VectorEmbedding::Model` embedder so the
  # Assistant domain can request an embedding for arbitrary text without
  # reaching into the shared concern. Wraps any underlying inference error
  # in `Assistant::Embedder::Error` so callers can rescue one domain-scoped
  # exception class.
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

- [ ] **Step 2: Create the smoke spec (tagged `:embedder`)**

Create `spec/domains/assistant/services/assistant/embedder_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

# Real model inference is slow + CPU-heavy. Opt-in via the :embedder tag.
# Run with: RUN_EMBEDDER_TESTS=1 bundle exec rspec spec/domains/assistant/services/assistant/embedder_spec.rb
RSpec.describe Assistant::Embedder, :embedder do
  describe ".call" do
    it "returns a numeric float vector" do
      vec = described_class.call("queue Donnie")

      expect(vec).to be_an(Array)
      expect(vec).not_to be_empty
      expect(vec.first).to be_a(Float)
    end

    it "produces a higher cosine similarity for semantically related text than unrelated text" do
      donnie      = described_class.call("Donnie")
      donnie_full = described_class.call("Donnie Greenfelder (PXX48)")
      unrelated   = described_class.call("cancel the order")

      related_sim   = Assistant::ConfirmGate.send(:cosine, donnie, donnie_full)
      unrelated_sim = Assistant::ConfirmGate.send(:cosine, donnie, unrelated)

      expect(related_sim).to be > 0.5
      expect(related_sim).to be > unrelated_sim
    end

    it "wraps underlying errors in Assistant::Embedder::Error" do
      allow(VectorEmbedding::Model).to receive(:embed).and_raise(RuntimeError, "model offline")

      expect {
        described_class.call("anything")
      }.to raise_error(Assistant::Embedder::Error, /model offline/)
    end
  end
end
```

> The second test references `Assistant::ConfirmGate.send(:cosine, ...)` — that helper doesn't exist yet (added in Task 3). The smoke spec is skipped by default, so this forward reference is harmless. If you opt-in to the embedder tag BEFORE Task 3 lands, that test will fail with NameError; that's expected.

- [ ] **Step 3: Verify the smoke spec is excluded from the default suite**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/embedder_spec.rb
```

Expected: `0 examples, 0 failures` — all tests filtered out by the `:embedder` tag exclusion from Task 1.

The third example (`wraps underlying errors`) is NOT tagged `:embedder` at the example level, only the whole describe block is. That means it's also excluded. If you want it to always run, move it to a separate describe block without the tag. For this plan, keep it tagged — the whole file is opt-in. We test error wrapping via `confirm_gate_spec.rb` (Task 3) instead.

Actually, re-read the spec above: the `:embedder` tag is on the `describe` block. All three examples inherit it. All three are excluded by default. The wrap-error test is genuinely covered by Task 3's stubbed-embedder tests, so this is fine.

- [ ] **Step 4: Manually opt-in once to confirm the real model works**

```bash
RUN_EMBEDDER_TESTS=1 with-rvm bundle exec rspec spec/domains/assistant/services/assistant/embedder_spec.rb
```

Expected: 3 examples, 0 failures. First test verifies vector shape. Second verifies semantic similarity property (the design's core assumption — if this fails, the 0.7 threshold is meaningless). Third verifies error wrapping.

If the second test fails because the model returns much lower similarities than expected, the 0.7 threshold in Task 3 needs to be tuned down. Investigate before proceeding.

- [ ] **Step 5: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/embedder.rb spec/domains/assistant/services/assistant/embedder_spec.rb
```

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/embedder.rb spec/domains/assistant/services/assistant/embedder_spec.rb
git commit -m "✨ Assistant::Embedder: thin wrapper for ad-hoc text embedding"
```

---

## Task 3: Refactor `ConfirmGate.option_pick?` + cosine helper (TDD)

**Files:**
- Modify: `app/domains/assistant/services/assistant/confirm_gate.rb`
- Modify: `spec/domains/assistant/services/assistant/confirm_gate_spec.rb` (create if missing)

Add the `COSINE_THRESHOLD` constant, private helpers (`option_value`, `option_label`, `cosine_match?`, `cosine`), and refactor `option_pick?` to use them. The singular `option_pick` and `evaluate`/`affirmative?`/`negative?` methods are unchanged.

- [ ] **Step 1: Check whether `confirm_gate_spec.rb` exists**

```bash
ls spec/domains/assistant/services/assistant/confirm_gate_spec.rb 2>&1
```

If it exists, you'll add tests to it. If not, create it from scratch using the template below.

- [ ] **Step 2: Write the failing tests**

Create OR add to `spec/domains/assistant/services/assistant/confirm_gate_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ConfirmGate do
  describe ".option_pick?" do
    context "with an empty options array" do
      it "matches a bare digit via the legacy regex" do
        expect(described_class.option_pick?("1", [])).to be true
        expect(described_class.option_pick?(" 2 ", [])).to be true
        expect(described_class.option_pick?("(3)", [])).to be true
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

      it "matches exactly on a value via the fast path (no embedder call)" do
        expect(Assistant::Embedder).not_to receive(:call)

        expect(described_class.option_pick?("1", options)).to be true
        expect(described_class.option_pick?(" 2 ", options)).to be true
      end

      it "returns false for an out-of-range bare digit (strict — no legacy regex when options non-empty)" do
        # Stub embedder so all comparisons fall below threshold.
        allow(Assistant::Embedder).to receive(:call).and_return([1.0, 0.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Donnie Greenfelder (PXX48)").and_return([0.0, 1.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Peggy Fadel (PY3ZE)").and_return([0.0, 0.0, 1.0])
        allow(Assistant::Embedder).to receive(:call).with("Cancel").and_return([0.0, 1.0, 1.0])

        expect(described_class.option_pick?("5", options)).to be false
      end

      it "matches when message embedding is cosine-similar (>= 0.7) to a label" do
        allow(Assistant::Embedder).to receive(:call).with("donnie").and_return([1.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Donnie Greenfelder (PXX48)").and_return([0.9, 0.1])
        allow(Assistant::Embedder).to receive(:call).with("Peggy Fadel (PY3ZE)").and_return([0.1, 0.9])
        allow(Assistant::Embedder).to receive(:call).with("Cancel").and_return([0.0, 1.0])

        expect(described_class.option_pick?("donnie", options)).to be true
      end

      it "returns false when no label is similar enough (below 0.7)" do
        allow(Assistant::Embedder).to receive(:call).with("xyz").and_return([1.0, 0.0])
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

      it "tolerates symbol-keyed option hashes" do
        sym_options = [{label: "Donnie Greenfelder (PXX48)", value: "1"}]

        expect(Assistant::Embedder).not_to receive(:call)
        expect(described_class.option_pick?("1", sym_options)).to be true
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

    it "returns -1.0 for opposite vectors" do
      expect(described_class.send(:cosine, [1.0, 0.0], [-1.0, 0.0])).to eq(-1.0)
    end

    it "returns 0.0 for zero vectors" do
      expect(described_class.send(:cosine, [0.0, 0.0], [1.0, 1.0])).to eq(0.0)
    end

    it "returns 0.0 for mismatched dimensions" do
      expect(described_class.send(:cosine, [1.0, 0.0], [1.0, 0.0, 0.0])).to eq(0.0)
    end

    it "returns 0.0 for nil or empty inputs" do
      expect(described_class.send(:cosine, nil, [1.0])).to eq(0.0)
      expect(described_class.send(:cosine, [1.0], nil)).to eq(0.0)
      expect(described_class.send(:cosine, [], [1.0])).to eq(0.0)
    end
  end
end
```

- [ ] **Step 3: Run tests to verify they fail**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/confirm_gate_spec.rb
```

Expected: 8+ failures. Errors will include:
- `wrong number of arguments` on the empty-array tests (current `option_pick?` signature is `(message, options)` with no default — pass `[]` works, but the body ignores it; the new tests will fail on the assertions).
- `NoMethodError: private method 'cosine' called` (cosine doesn't exist yet).

Adjust the expected error count based on whether the current code already has `options = []` default or not. The current code has `def option_pick?(message, options)` without default — but the existing call from `ConfirmGate.evaluate` is `option_pick?(user_message)` (1 arg) and somehow works. Verify by reading line 25 of `confirm_gate.rb` and the existing test of evaluate. If signature is 2-arg required, the new tests with `option_pick?(msg, [])` work; the existing `option_pick?(msg)` callsite raises `ArgumentError` — already broken in the current code base.

In either case, after Step 4 (implementation), all tests should pass.

- [ ] **Step 4: Implement the refactor**

Open `app/domains/assistant/services/assistant/confirm_gate.rb`. Replace the entire file content with:

```ruby
# frozen_string_literal: true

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
    #   3. Cosine similarity >= COSINE_THRESHOLD against any option's label
    #      (via Assistant::Embedder).
    #
    # Strict semantics when `options` is non-empty: a message like "5" against
    # options whose values are %w[1 2 3] returns false.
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

    # A "pending" signal exists when either:
    #   - legacy ai_session has a pending_action (v2 / pre-v3 paths), OR
    #   - v3 dispatch child chat is still open (SessionStore.pending?).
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

Key changes vs current file:
- `COSINE_THRESHOLD = 0.7` constant added.
- `option_pick?` body fully rewritten: empty-options fallback → exact value match → cosine match.
- 4 new private helpers: `option_value`, `option_label`, `cosine_match?`, `cosine`.
- `option_pick?` signature: `(message, options = [])` with default — `ConfirmGate.evaluate`'s 1-arg call still works.
- Singular `option_pick(message)` unchanged.
- `evaluate` unchanged in behavior — its `option_pick?(user_message)` call lands in the empty-options branch (regex fallback).
- The duplicate `option_pick?(message, options)` definition in the current file (line 25 that ignores `options`) is REMOVED.

- [ ] **Step 5: Run tests to verify they pass**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/confirm_gate_spec.rb
```

Expected: all examples pass. 13+ examples covering option_pick? (regex fallback, exact-value fast path, strict no-match for out-of-range digit, cosine match, cosine no-match, error propagation, symbol-keyed options) and cosine math (identical/orthogonal/opposite/zero/mismatched/nil).

- [ ] **Step 6: Run the broader assistant suite to catch regressions**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/
```

Expected: all green. Particularly check `parsed_dispatch_response_spec.rb`, `orchestrator_spec.rb` — none should break.

- [ ] **Step 7: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/confirm_gate.rb spec/domains/assistant/services/assistant/confirm_gate_spec.rb
```

- [ ] **Step 8: Commit**

```bash
git add app/domains/assistant/services/assistant/confirm_gate.rb spec/domains/assistant/services/assistant/confirm_gate_spec.rb
git commit -m "✨ ConfirmGate.option_pick?: exact-value + cosine similarity against labels"
```

---

## Task 4: Orchestrator rescue + INVALID_ANSWER_REPLY + e2e error path

**Files:**
- Modify: `app/domains/assistant/services/assistant/orchestrator.rb`
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`

Add the new reply constant + a rescue clause in `run_pipeline` that catches `Assistant::Embedder::Error`, logs, and broadcasts the friendly clarification. Cover with a stubbed e2e example.

- [ ] **Step 1: Add the constant**

Open `app/domains/assistant/services/assistant/orchestrator.rb`. Find the constants section (currently `NEGATIVE_REPLY`, `MAX_DISPATCH_TURNS`, `ITERATION_CAP_REPLY`, `PARSE_FAILURE_REPLY` at lines 17–20). Add after `PARSE_FAILURE_REPLY`:

```ruby
    INVALID_ANSWER_REPLY = "I couldn't make sense of that reply — could you rephrase or pick one of the options I showed?"
```

- [ ] **Step 2: Add the rescue clause in `run_pipeline`**

In the same file, find the `def run_pipeline(message:)` method (currently starts at line 41 with `# rubocop:disable Metrics/MethodLength`). Add a rescue clause to the method body. Two patterns work:

**Pattern A — inline rescue using `def ... rescue ... end`:**

```ruby
def run_pipeline(message:)
  # ... existing body unchanged ...
rescue Assistant::Embedder::Error => e
  Rails.logger.error("[Orchestrator] Embedder failure: #{e.message}")
  chat.add_message(role: :assistant, content: INVALID_ANSWER_REPLY)
end
```

This places the rescue at the END of the method body, before the closing `end`. The method-level rescue catches any `Embedder::Error` raised during pipeline execution.

**Pattern B — explicit `begin/rescue` block** is also fine; pick whichever reads better with the existing method shape.

Read the current method to choose the cleanest placement. The current method ends with the `case parsed.status` block — add the rescue right before the closing `end` of `run_pipeline`.

> Note: `run_pipeline` is called from inside `Orchestrator#call`. The rescue inside `run_pipeline` means the broadcast happens before bubbling — `#call` sees a normal return value. The transaction-scope question: this orchestrator doesn't wrap in `ActiveRecord::Base.transaction` explicitly (the v3 commit history shows `transaction { run_pipeline ... }` may have been there at one point; check current orchestrator.rb). If a transaction wraps, the rescue is INSIDE the transaction, so the broadcast message commits cleanly. If no transaction, no concern.

- [ ] **Step 3: Add the e2e example**

Append the following describe block to `spec/domains/assistant/orchestrator_flows_spec.rb` before the final `end`:

```ruby
  describe "Orchestrator embedder failure path" do
    it "broadcasts INVALID_ANSWER_REPLY and leaves dispatch open when option_pick? raises Embedder::Error" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:customer_ops)
      allow(Assistant::ConfirmGate).to receive(:option_pick?).and_raise(Assistant::Embedder::Error, "model failed")

      # Stage an open dispatch chat so dispatch_open? is true and resolve_category's
      # ConfirmGate.option_pick? branch is taken.
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
      dispatch.assistant_messages.create!(role: :assistant, content: '{"status":"confirmation","options":[{"label":"X","value":"1"}]}')
      dispatch.update!(ai_session: dispatch.ai_session.merge("category" => "customer_ops"))

      Assistant::Orchestrator.call(chat: chat, message: "donnie")

      reply = chat.reload.assistant_messages.where(role: "assistant").last.content
      expect(reply).to eq(Assistant::Orchestrator::INVALID_ANSWER_REPLY)

      # Dispatch chat is NOT closed — staff can retry.
      expect(chat.children.status_open.where(agent: "Assistant::DispatchAgent").count).to eq(1)
    end
  end
```

> The stub of `Assistant::ConfirmGate.option_pick?` to raise `Embedder::Error` is what we'd see if the model genuinely failed. The dispatch chat creation step (`create_agent!` + assistant_message) mirrors what `Orchestrator#resolve_chat_dispatch` does, so `dispatch_open?` returns true and `resolve_category` calls `option_pick?` (triggering the rescue).
>
> If the spec setup fails because `create_agent!` doesn't accept `:category` or because `previous_message` is nil and crashes elsewhere, adjust the setup to match the actual orchestrator behavior. The intent is: open dispatch chat exists, staff sends a non-affirmative non-bare-digit message, option_pick? raises, rescue fires.

- [ ] **Step 4: Run the new e2e example**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Orchestrator embedder failure path"
```

Expected: 1 example, 0 failures.

If it fails because the orchestrator doesn't catch the error, the rescue placement in Step 2 is wrong. Investigate by reading the error trace.

- [ ] **Step 5: Run the broader orchestrator flow spec to catch regressions**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: all existing scenarios + the new error-path example pass.

- [ ] **Step 6: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/orchestrator.rb spec/domains/assistant/orchestrator_flows_spec.rb
```

- [ ] **Step 7: Commit**

```bash
git add app/domains/assistant/services/assistant/orchestrator.rb spec/domains/assistant/orchestrator_flows_spec.rb
git commit -m "✨ Orchestrator: rescue Embedder::Error → broadcast INVALID_ANSWER_REPLY"
```

---

## Task 5: Final verification

**Files:** None — verification only.

- [ ] **Step 1: Run the full assistant domain spec**

```bash
with-rvm bundle exec rspec spec/domains/assistant/
```

Expected: all green (modulo pre-existing failures noted at the end of the prior options-field plan — those are not introduced by this work).

If you see new failures that weren't there before Task 1, investigate immediately. They're caused by something in this plan.

- [ ] **Step 2: Confirm the `:embedder` smoke spec still works end-to-end**

```bash
RUN_EMBEDDER_TESTS=1 with-rvm bundle exec rspec spec/domains/assistant/services/assistant/embedder_spec.rb
```

Expected: 3 examples, 0 failures.

If the second test ("higher cosine similarity for related text") fails, the cosine math or threshold is off. Investigate but do not change the threshold without flagging — 0.7 is a deliberate design call.

- [ ] **Step 3: Rubocop on all changed files**

```bash
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/confirm_gate.rb \
  app/domains/assistant/services/assistant/embedder.rb \
  app/domains/assistant/services/assistant/orchestrator.rb \
  spec/spec_helper.rb \
  spec/domains/assistant/services/assistant/confirm_gate_spec.rb \
  spec/domains/assistant/services/assistant/embedder_spec.rb \
  spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: no offenses.

- [ ] **Step 4: Commit any final cleanup**

If verification surfaced a small fix:

```bash
git add -p
git commit -m "🚨 Rubocop + cleanup after option_pick? cosine refactor"
```

If everything was already green, no final commit needed.

---

## Out of scope (deferred)

- **Caching label embeddings** on the dispatch chat record. Per-turn computation is the v1 approach; revisit if latency becomes a real concern.
- **Replacing the model** (`intfloat/multilingual-e5-large`). Reuse the project's existing choice for consistency.
- **Singular `option_pick(message)` refactor** to accept options and return the picked option Hash. Explicitly out of scope per user choice.
- **Threading the options array into `ConfirmGate.evaluate`** so the safety gate can also use cosine matches. Current scope keeps `evaluate` regex-only — write safety stays deterministic.
- **Surfacing options to the parent chat broadcast** for UI button rendering. Tracked separately in the 2026-05-23 options-field spec.

---

## Self-review notes

- **Spec coverage:** Goal 1 (use options array) → Task 3. Goal 2 (exact value match) → Task 3 Step 4 + spec. Goal 3 (cosine match ≥ 0.7) → Task 3 + smoke spec in Task 2. Goal 4 (legacy fallback for empty options) → Task 3 spec covers it explicitly. Goal 5 (surface embedder failure) → Task 4.
- **No placeholders:** Every step has either complete code or an exact command. The "adjust during implementation" notes in Task 4 are for the implementer to adapt the e2e stub if the orchestrator setup details differ — they're guidance, not deferred work.
- **Type consistency:** `Assistant::Embedder.call(text)` returns Array<Float> everywhere. `option_pick?` takes `(message, options = [])` and returns Boolean. `Assistant::Embedder::Error` class is consistently named.
- **Test isolation:** Task 3's tests stub `Assistant::Embedder.call` directly, so they don't touch the real model. Task 2's tests use `:embedder` tag for opt-in real-model runs. Task 4's e2e test stubs `ConfirmGate.option_pick?` directly to raise — doesn't need the model either.
