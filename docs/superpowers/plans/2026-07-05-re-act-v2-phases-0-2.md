# ReAct v2 Module — Phases 0–2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the standalone `ReAct` module (spec v2.2, Phases 0–2) at `app/domains/re_act/`: runtime spike, pure domain core, and the `RunAgent` loop green against fakes.

**Architecture:** Hexagonal core under `app/domains/re_act/services/` — `ReAct::Domain::*` (pure dry-struct value objects + ports, zero IO) and `ReAct::Application::*` (the loop, envelope builder, prompt assembly) wired through dry-container/dry-auto_inject. No ActiveRecord, ruby_llm, or Redis anywhere in this slice; the LLM boundary is the `ChatSession` port, faked in specs.

**Tech Stack:** Ruby 3.3.7 (RVM), Rails 7, dry-struct 1.8 / dry-types 1.8 / dry-monads 1.8.3 / dry-container 0.11 / dry-auto_inject (added in Task 1), RSpec.

**Source documents:**
- Semantics authority: `docs/re_act/re_act_specification_v2.md` (spec v2.2 — §references below point here)
- Approved design: `docs/superpowers/specs/2026-07-05-re-act-v2-implementation-design.md`

## Global Constraints

- Every Ruby file starts with `# frozen_string_literal: true`.
- Freeze constant values; prefer symbols for hash-structure defaults (project CLAUDE.md).
- **Dependency rule (spec §3):** nothing under `app/domains/re_act/` may reference `ruby_llm`, Redis, or ActiveRecord in this slice. `domain/` may use only dry-struct/dry-types; `application/` may additionally use dry-monads/dry-container/dry-auto_inject.
- All Ruby commands via `with-rvm` (RVM shell function; e.g. `with-rvm bundle exec rspec`). Prefix shell commands with `rtk`.
- Commits: gitmoji style (see `git log --oneline`), **no** Co-Authored-By trailer. Commit permission granted for this session.
- Specs live under `spec/domains/re_act/`, mirroring `domain/` and `application/`; shared examples in `spec/support/shared_examples/`. All specs `require "rails_helper"`.
- Zeitwerk mapping: `app/domains/re_act/services/` is an autoload root for `ReAct::*` (auto-discovered by `config/application.rb` — no config change needed). `services/domain/types.rb` → `ReAct::Domain::Types`, etc.
- Documented deviations from spec (approved in design doc): step classes live under `ReAct::Domain::Steps::`; `InterruptSignal` port gains `acquire` (the fence CAS `RunAgent` calls); `projection` is an injected dependency; `route_decision` raises `NotImplementedError`; `RunAgent#call` flips `chat.failed!` on abort reasons (the §5.2 durable-shadow write the spec listing leaves implicit).

---

### Task 1: Commit design doc, add dry-auto_inject

**Files:**
- Modify: `Gemfile` (via `bundle add`)
- Commit: `docs/superpowers/specs/2026-07-05-re-act-v2-implementation-design.md`

**Interfaces:**
- Produces: `Dry::AutoInject` available app-wide; design doc in git history.

- [ ] **Step 1: Commit the approved design doc**

```bash
rtk git add docs/superpowers/specs/2026-07-05-re-act-v2-implementation-design.md
rtk git commit -m "📝 Add ReAct v2 Phases 0–2 implementation design"
```

- [ ] **Step 2: Add the gem**

Run: `with-rvm bundle add dry-auto_inject`
Expected: Gemfile gains `gem "dry-auto_inject"`; `bundle install` succeeds.

- [ ] **Step 3: Sanity-check the API**

Run: `with-rvm ruby -e 'require "dry/auto_inject"; require "dry/container"; c = Class.new { extend Dry::Container::Mixin }; c.register(:x) { 42 }; im = Dry::AutoInject(c); k = Class.new { include im["x"] }; puts k.new.x'`
Expected: `42`

- [ ] **Step 4: Commit**

```bash
rtk git add Gemfile Gemfile.lock
rtk git commit -m "➕ Add dry-auto_inject for ReAct container wiring"
```

---

### Task 2: Phase 0 spike — halt / re-entry / final-turn / ToolCall-id

**Files:**
- Create: `docs/re_act/spike/phase0_spike.rb`
- Modify: `docs/superpowers/specs/2026-07-05-re-act-v2-implementation-design.md` (findings + SQLite→Postgres amendment)

**Interfaces:**
- Produces: written PASS/FAIL findings for spec §12 asserts 1–3 and the answer to "how does an executing tool learn its own ToolCall row id" (needed by Phase 4's `spawning_tool_call`). No production code.

This task is exploratory — TDD does not apply. The script is throwaway; treat runtime surprises as findings, not failures. It uses scratch `spike_*` tables on the **dev Postgres** (sqlite3 is not in the bundle), mirroring the proven `acts_as_*` option wiring of `Assistant::Chat`/`Message`/`ToolCall`/`AIModel`.

- [ ] **Step 1: Write the spike script**

```ruby
# frozen_string_literal: true

# THROWAWAY SPIKE — spec v2.2 §12, asserts 1–3 + ToolCall-id question (Q4).
# Run:      with-rvm bin/rails runner docs/re_act/spike/phase0_spike.rb
# Fallback: SPIKE_MODEL=mistral-large-latest with-rvm bin/rails runner docs/re_act/spike/phase0_spike.rb
# Creates and drops spike_* tables in the dev database. Deleted after Phase 3
# confirms its findings.

MODEL = ENV.fetch("SPIKE_MODEL", "mistral-small-latest")

ActiveRecord::Schema.define do
  create_table :spike_models, force: true do |t|
    t.string :model_id, null: false
    t.string :name, null: false
    t.string :provider, null: false
    t.jsonb :modalities, default: {}
    t.jsonb :capabilities, default: []
    t.jsonb :pricing, default: {}
    t.jsonb :metadata, default: {}
    t.timestamps
  end
  create_table :spike_chats, force: true do |t|
    t.bigint :spike_model_id
    t.timestamps
  end
  create_table :spike_messages, force: true do |t|
    t.string :role, null: false
    t.text :content
    t.json :content_raw
    t.integer :input_tokens
    t.integer :output_tokens
    t.bigint :spike_chat_id, null: false
    t.bigint :spike_model_id
    t.bigint :spike_tool_call_id
    t.timestamps
  end
  create_table :spike_tool_calls, force: true do |t|
    t.string :tool_call_id, null: false
    t.string :name, null: false
    t.jsonb :arguments, default: {}
    t.bigint :spike_message_id, null: false
    t.timestamps
  end
end

class SpikeModel < ApplicationRecord
  acts_as_model chats: :chats, chat_class: "SpikeChat", chats_foreign_key: :spike_model_id
end

class SpikeChat < ApplicationRecord
  acts_as_chat messages: :messages, message_class: "SpikeMessage",
    messages_foreign_key: :spike_chat_id,
    model: :model, model_class: "SpikeModel", model_foreign_key: :spike_model_id
end

class SpikeMessage < ApplicationRecord
  acts_as_message chat: :chat, chat_class: "SpikeChat", chat_foreign_key: :spike_chat_id,
    tool_calls: :tool_calls, tool_call_class: "SpikeToolCall",
    tool_calls_foreign_key: :spike_message_id,
    model: :model, model_class: "SpikeModel", model_foreign_key: :spike_model_id

  # Same FK-derivation workaround as Assistant::Message.
  belongs_to :parent_tool_call, class_name: "SpikeToolCall",
    foreign_key: :spike_tool_call_id, optional: true
end

class SpikeToolCall < ApplicationRecord
  acts_as_tool_call message: :message, message_class: "SpikeMessage",
    message_foreign_key: :spike_message_id, result_foreign_key: :spike_tool_call_id
end

EVENTS = []

class SpikeLookup < RubyLLM::Tool
  description "Looks up the internal code for a city. Always use this tool when asked for a city code."
  param :city, desc: "City name"

  def execute(city:)
    EVENTS << { tool_executed: city }
    halt("code for #{city} is ZX-99")
  end
end

def report(name, passed, detail = nil)
  puts format("%-60s %s %s", name, passed ? "PASS" : "FAIL", detail)
end

begin
  model = SpikeModel.create!(model_id: MODEL, name: MODEL, provider: "mistral")
  chat  = SpikeChat.create!(model: model)
  chat.with_tool(SpikeLookup)

  # Q4 probe — what does the runtime hand us at tool-call time?
  begin
    chat.on_tool_call { |tc| EVENTS << { on_tool_call: tc.id } }
  rescue NoMethodError
    EVENTS << { on_tool_call: :not_exposed_on_acts_as_chat }
  end

  # ── Assert 1: halt stops auto-continuation ────────────────────────────────
  chat.ask("What is the city code for Paris? Use your tool.")
  roles = chat.messages.order(:id).pluck(:role)
  report("1. halt stops auto-continuation",
         EVENTS.count { |e| e[:tool_executed] } == 1 && roles == %w[user assistant tool],
         roles.inspect)

  # ── Assert 2: chat.complete re-enters from the persisted transcript ──────
  chat.complete
  last = chat.messages.order(:id).last
  report("2. chat.complete re-enters", last.role == "assistant", last.role)

  # ── Assert 3: final turn = assistant message without tool calls ──────────
  report("3. final-turn detection", last.role == "assistant" && last.tool_calls.none?)

  # ── Q4: executing tool → its own ToolCall row ─────────────────────────────
  llm_ids = EVENTS.filter_map { |e| e[:on_tool_call] }
  rows    = SpikeToolCall.pluck(:tool_call_id, :id).to_h
  puts "Q4 findings:"
  puts "  on_tool_call ids seen: #{llm_ids.inspect}"
  puts "  persisted tool_call_id → row id: #{rows.inspect}"
  puts "  (row lookup: SpikeToolCall.find_by(tool_call_id: <llm id>) — unique index)"
ensure
  ActiveRecord::Migration.suppress_messages do
    %i[spike_tool_calls spike_messages spike_chats spike_models].each do |t|
      ActiveRecord::Migration.drop_table(t, if_exists: true)
    end
  end
end
```

- [ ] **Step 2: Run the spike**

Run: `with-rvm bin/rails runner docs/re_act/spike/phase0_spike.rb`
Expected: three PASS lines and printed Q4 findings. If assert 1 fails on tool-call quality (model never calls the tool), rerun with `SPIKE_MODEL=mistral-large-latest`. If assert 1 fails structurally (gem auto-continues past halt), STOP — the spec's pinned fallback (manual message management behind `ChatSession`, §12) must be recorded in the design doc before Phase 2, and the plan's later tasks are unaffected (the port hides it).

- [ ] **Step 3: Record findings in the design doc**

Append to `docs/superpowers/specs/2026-07-05-re-act-v2-implementation-design.md`:

```markdown
## Spike Findings (Phase 0, run 2026-07-05)

- Assert 1 (halt stops auto-continuation): <PASS/FAIL + model used>
- Assert 2 (chat.complete re-enters): <PASS/FAIL>
- Assert 3 (final-turn detection): <PASS/FAIL>
- Q4 (ToolCall row id): <e.g. "the LLM tool_call id is exposed via chat.on_tool_call;
  the persisted row is recoverable via ToolCall.find_by(tool_call_id:) — unique index.
  Phase 3's adapter should capture it there.">
- Amendment: spike ran on scratch Postgres tables (sqlite3 not bundled), not SQLite as
  §3 of this doc originally said.
```

Replace the `<...>` placeholders with the actual observed results before committing.

- [ ] **Step 4: Commit**

```bash
rtk git add docs/re_act/spike/phase0_spike.rb docs/superpowers/specs/2026-07-05-re-act-v2-implementation-design.md
rtk git commit -m "⚗️ ReAct Phase 0 spike: halt, re-entry, final-turn, ToolCall-id findings"
```

---

### Task 3: Domain types + errors

**Files:**
- Create: `app/domains/re_act/services/domain/types.rb`
- Create: `app/domains/re_act/services/domain/errors.rb`
- Test: `spec/domains/re_act/domain/types_spec.rb`

**Interfaces:**
- Produces: `ReAct::Domain::Types::NonBlank`, `::Depth`, plus the standard dry-types nested modules (`Types::Strict::*`, `Types::Coercible::*`, `Types::Bool`, …) — every later domain struct uses these. `ReAct::Domain::Errors::{MaxStepsExceeded, MaxDepthExceeded, LlmUnavailable, ConcurrentDelegation, ReservedKeyCollision}`.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::Types do
  describe "NonBlank" do
    it "accepts a non-empty string" do
      expect(described_class::NonBlank["hello"]).to eq("hello")
    end

    it "rejects an empty string" do
      expect { described_class::NonBlank[""] }.to raise_error(Dry::Types::ConstraintError)
    end

    it "rejects nil" do
      expect { described_class::NonBlank[nil] }.to raise_error(Dry::Types::CoercionError)
    end
  end

  describe "Depth" do
    it "accepts zero" do
      expect(described_class::Depth[0]).to eq(0)
    end

    it "rejects negatives" do
      expect { described_class::Depth[-1] }.to raise_error(Dry::Types::ConstraintError)
    end
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/types_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Domain`

- [ ] **Step 3: Implement**

`app/domains/re_act/services/domain/types.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    module Types
      include Dry.Types()

      NonBlank = Strict::String.constrained(min_size: 1)
      Depth    = Strict::Integer.constrained(gteq: 0)
    end
  end
end
```

`app/domains/re_act/services/domain/errors.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    module Errors
      MaxStepsExceeded     = Class.new(StandardError)
      MaxDepthExceeded     = Class.new(StandardError)
      LlmUnavailable       = Class.new(StandardError)
      ConcurrentDelegation = Class.new(StandardError)
      ReservedKeyCollision = Class.new(StandardError)
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/types_spec.rb`
Expected: PASS (5 examples)

- [ ] **Step 5: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act --autocorrect` — fix any remaining offenses by hand.

```bash
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct domain: Types and Errors (spec §4.1, §4.9)"
```

---

### Task 4: Step value objects

**Files:**
- Create: `app/domains/re_act/services/domain/steps/thought.rb`, `.../action.rb`, `.../observation.rb`, `.../final_answer.rb`
- Test: `spec/domains/re_act/domain/steps_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Domain::Types` (Task 3).
- Produces: `ReAct::Domain::Steps::Thought.new(text:)`, `Steps::Action.new(tool_name:, arguments: {})`, `Steps::Observation.new(content:, success: true)`, `Steps::FinalAnswer.new(text:)` — all immutable `Dry::Struct`s. Trajectory (Task 5), breaker (Task 8), and the RunAgent specs build these.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "ReAct::Domain::Steps" do
  describe ReAct::Domain::Steps::Thought do
    it "requires non-blank text" do
      expect { described_class.new(text: "") }.to raise_error(Dry::Struct::Error)
      expect(described_class.new(text: "hm").text).to eq("hm")
    end
  end

  describe ReAct::Domain::Steps::Action do
    it "defaults arguments to a frozen empty hash" do
      action = described_class.new(tool_name: "lookup")
      expect(action.arguments).to eq({})
      expect(action.arguments).to be_frozen
    end

    it "requires a tool name" do
      expect { described_class.new(tool_name: "") }.to raise_error(Dry::Struct::Error)
    end
  end

  describe ReAct::Domain::Steps::Observation do
    it "defaults success to true" do
      expect(described_class.new(content: "ok").success).to be(true)
    end

    it "coerces content to string" do
      expect(described_class.new(content: 42).content).to eq("42")
    end

    it "carries success: false as recoverable-error feedback" do
      expect(described_class.new(content: "no rows", success: false).success).to be(false)
    end
  end

  describe ReAct::Domain::Steps::FinalAnswer do
    it "requires non-blank text" do
      expect { described_class.new(text: "") }.to raise_error(Dry::Struct::Error)
    end
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/steps_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Domain::Steps`

- [ ] **Step 3: Implement (one class per file)**

`app/domains/re_act/services/domain/steps/thought.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    module Steps
      class Thought < Dry::Struct
        attribute :text, Types::NonBlank
      end
    end
  end
end
```

`app/domains/re_act/services/domain/steps/action.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    module Steps
      class Action < Dry::Struct
        attribute :tool_name, Types::NonBlank
        attribute :arguments, Types::Strict::Hash.default({}.freeze)
      end
    end
  end
end
```

`app/domains/re_act/services/domain/steps/observation.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    module Steps
      # A tool's response — success payload OR recoverable error text.
      # Errors become observations (feedback the model replans around), never
      # exceptions (spec §4.2 design rationale).
      class Observation < Dry::Struct
        attribute :content, Types::Coercible::String
        attribute :success, Types::Bool.default(true)
      end
    end
  end
end
```

`app/domains/re_act/services/domain/steps/final_answer.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    module Steps
      class FinalAnswer < Dry::Struct
        attribute :text, Types::NonBlank
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/steps_spec.rb`
Expected: PASS (7 examples)

- [ ] **Step 5: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act --autocorrect`

```bash
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct domain: Thought/Action/Observation/FinalAnswer steps (spec §4.2)"
```

---

### Task 5: Trajectory read model + invariants

**Files:**
- Create: `app/domains/re_act/services/domain/trajectory.rb`
- Test: `spec/domains/re_act/domain/trajectory_spec.rb`

**Interfaces:**
- Consumes: `Steps::*` (Task 4), `Types` (Task 3).
- Produces: `ReAct::Domain::Trajectory.new(goal:, depth:, steps: [])` with `#finished?`, `#action_count`, `#final_answer`, `#failure_streak`, `#failed_count_for(tool_name)`, `#violations` (array of symbols), `#valid?`. Breaker (Task 8) and RunAgent (Tasks 14–15) consume this.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::Trajectory do
  def steps_mod = ReAct::Domain::Steps

  def thought(text = "hm")        = steps_mod::Thought.new(text:)
  def action(tool = "lookup")     = steps_mod::Action.new(tool_name: tool)
  def obs(success: true, c: "ok") = steps_mod::Observation.new(content: c, success:)
  def final(text = "done")        = steps_mod::FinalAnswer.new(text:)

  def trajectory(*steps)
    described_class.new(goal: "test goal", depth: 0, steps:)
  end

  describe "#finished?" do
    it "is true only when the last step is a FinalAnswer" do
      expect(trajectory(thought, action, obs, final)).to be_finished
      expect(trajectory(thought, action, obs)).not_to be_finished
      expect(trajectory).not_to be_finished
    end
  end

  describe "#action_count" do
    it "counts only actions" do
      expect(trajectory(thought, action, obs, thought, action, obs).action_count).to eq(2)
    end
  end

  describe "#final_answer" do
    it "returns the final answer step or nil" do
      expect(trajectory(action, obs, final("42")).final_answer.text).to eq("42")
      expect(trajectory(action, obs).final_answer).to be_nil
    end
  end

  describe "#failure_streak" do
    it "counts trailing consecutive failed observations" do
      t = trajectory(action, obs(success: false), action, obs(success: false))
      expect(t.failure_streak).to eq(2)
    end

    it "is broken by a successful observation" do
      t = trajectory(action, obs(success: false), action, obs, action, obs(success: false))
      expect(t.failure_streak).to eq(1)
    end

    it "is zero on an empty or successful trajectory" do
      expect(trajectory.failure_streak).to eq(0)
      expect(trajectory(action, obs).failure_streak).to eq(0)
    end
  end

  describe "#failed_count_for" do
    it "counts failed observations paired to the named tool across the whole run" do
      t = trajectory(
        action("db"),   obs(success: false),
        action("web"),  obs,
        action("db"),   obs(success: false)
      )
      expect(t.failed_count_for("db")).to eq(2)
      expect(t.failed_count_for("web")).to eq(0)
    end
  end

  describe "#violations" do
    it "is empty for a well-formed trajectory" do
      expect(trajectory(thought, action, obs, final).violations).to be_empty
    end

    it "flags an observation not following an action" do
      expect(trajectory(thought, obs).violations).to include(:observation_without_action)
      expect(trajectory(obs).violations).to include(:observation_without_action)
    end

    it "flags steps after a final answer" do
      expect(trajectory(final, thought).violations).to include(:steps_after_final_answer)
    end

    it "flags more than one pending action" do
      expect(trajectory(action, action).violations).to include(:multiple_pending_actions)
    end

    it "allows exactly one pending action (awaiting its observation)" do
      expect(trajectory(thought, action).violations).to be_empty
    end
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/trajectory_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Domain::Trajectory`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    # Read-model projection of a chat's messages into domain steps (spec §4.3).
    # Constructed by TrajectoryProjection (Phase 3) or test fakes — never
    # mutated; all loop decisions (budget, breaker, finish) derive from it.
    class Trajectory < Dry::Struct
      Step = Steps::Thought | Steps::Action | Steps::Observation | Steps::FinalAnswer

      attribute :goal,  Types::NonBlank
      attribute :depth, Types::Depth
      attribute :steps, Types::Array.of(Step).default([].freeze)

      def finished? = steps.last.is_a?(Steps::FinalAnswer)

      def action_count = steps.count { |step| step.is_a?(Steps::Action) }

      def final_answer = steps.reverse.find { |step| step.is_a?(Steps::FinalAnswer) }

      # Trailing consecutive failed observations — the run-level breaker input.
      def failure_streak
        steps.reverse
             .take_while { |step| !step.is_a?(Steps::FinalAnswer) }
             .select { |step| step.is_a?(Steps::Observation) }
             .take_while { |step| !step.success }
             .count
      end

      # Failed observations paired (by adjacency) to the named tool's actions —
      # the per-tool breaker input.
      def failed_count_for(tool_name)
        last_action = nil
        steps.count do |step|
          case step
          when Steps::Action
            last_action = step
            false
          when Steps::Observation
            !step.success && last_action&.tool_name == tool_name
          else
            false
          end
        end
      end

      # Spec §4.3 invariants; doubles as corrupt-history detection after
      # crashes or torn fence overlaps (checked by the resuming job, Phase 3).
      def violations
        list = []
        list << :observation_without_action if observation_without_action?
        list << :steps_after_final_answer   if steps_after_final_answer?
        list << :multiple_pending_actions   if pending_action_count > 1
        list
      end

      def valid? = violations.empty?

      private

      def observation_without_action?
        return true if steps.first.is_a?(Steps::Observation)

        steps.each_cons(2).any? do |prev, curr|
          curr.is_a?(Steps::Observation) && !prev.is_a?(Steps::Action)
        end
      end

      def steps_after_final_answer?
        index = steps.index { |step| step.is_a?(Steps::FinalAnswer) }
        !index.nil? && index < steps.size - 1
      end

      def pending_action_count
        steps.reduce(0) do |pending, step|
          case step
          when Steps::Action      then pending + 1
          when Steps::Observation then pending.positive? ? pending - 1 : pending
          else pending
          end
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/trajectory_spec.rb`
Expected: PASS (13 examples)

- [ ] **Step 5: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act --autocorrect`

```bash
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct domain: Trajectory read model with §4.3 invariants"
```

---

### Task 6: Policy, AgentConfig, Elicitation

**Files:**
- Create: `app/domains/re_act/services/domain/policy.rb`
- Create: `app/domains/re_act/services/domain/agent_config.rb`
- Create: `app/domains/re_act/services/elicitation.rb`
- Test: `spec/domains/re_act/domain/policy_spec.rb`, `spec/domains/re_act/domain/agent_config_spec.rb`

**Interfaces:**
- Consumes: `Types`, `Policy` (this task).
- Produces: `ReAct::Domain::Policy.new` (all defaults per §4.4), `ReAct::Domain::AgentConfig.new(name:, description:, model:, role_prompt:, elicitation_prompt:, tools: [], policy:, output_schema: nil)`, `ReAct::Elicitation::ZERO_BUDGET` (String). Prompt (Task 12) and RunAgent specs consume `AgentConfig`.

- [ ] **Step 1: Write the failing specs**

`spec/domains/re_act/domain/policy_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::Policy do
  it "carries the spec §4.4 defaults" do
    policy = described_class.new
    expect(policy.max_steps).to eq(10)
    expect(policy.max_depth).to eq(2)
    expect(policy.step_timeout).to eq(60)
    expect(policy.max_consecutive_failures).to eq(3)
    expect(policy.tool_failure_threshold).to eq(2)
    expect(policy.confirmation_mode).to eq(:confirmable_tools)
    expect(policy.confirmation_ttl).to eq(86_400)
  end

  it "rejects unknown confirmation modes" do
    expect { described_class.new(confirmation_mode: :sometimes) }
      .to raise_error(Dry::Struct::Error)
  end
end
```

`spec/domains/re_act/domain/agent_config_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::AgentConfig do
  def config(**overrides)
    described_class.new(
      name: "researcher",
      description: "Delegates research",
      model: "mistral-small-latest",
      role_prompt: "You are a researcher.",
      elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
      **overrides
    )
  end

  it "builds with defaults: no tools, default policy, no output schema" do
    expect(config.tools).to eq([])
    expect(config.policy).to eq(ReAct::Domain::Policy.new)
    expect(config.output_schema).to be_nil
  end

  it "raises on a blank elicitation prompt — elicitation is deliberate (spec §9.3)" do
    expect { config(elicitation_prompt: "") }.to raise_error(Dry::Struct::Error)
  end

  it "raises when the elicitation prompt is omitted entirely" do
    expect {
      described_class.new(name: "x", description: "y", model: "z", role_prompt: "r")
    }.to raise_error(Dry::Struct::Error)
  end

  it "provides ZERO_BUDGET as a frozen never-ask policy" do
    expect(ReAct::Elicitation::ZERO_BUDGET).to be_frozen
    expect(ReAct::Elicitation::ZERO_BUDGET).to include("Budget: 0 questions")
  end
end
```

- [ ] **Step 2: Run to verify they fail**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/policy_spec.rb spec/domains/re_act/domain/agent_config_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Domain::Policy`

- [ ] **Step 3: Implement**

`app/domains/re_act/services/domain/policy.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    # Loop guards (spec §4.4): budgets, breaker thresholds, confirmation mode.
    class Policy < Dry::Struct
      attribute :max_steps,                Types::Strict::Integer.default(10)
      attribute :max_depth,                Types::Strict::Integer.default(2)
      attribute :step_timeout,             Types::Strict::Integer.default(60)
      attribute :max_consecutive_failures, Types::Strict::Integer.default(3)
      attribute :tool_failure_threshold,   Types::Strict::Integer.default(2)
      attribute :confirmation_mode,        Types::Strict::Symbol
        .enum(:never, :confirmable_tools, :all_actions)
        .default(:confirmable_tools)
      attribute :confirmation_ttl,         Types::Strict::Integer.default(86_400)
    end
  end
end
```

`app/domains/re_act/services/domain/agent_config.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    # The value object every run consumes (spec §4.5). elicitation_prompt is
    # REQUIRED with no default — never-ask must be an explicit choice (§9.3).
    class AgentConfig < Dry::Struct
      attribute :name,               Types::NonBlank
      attribute :description,        Types::NonBlank
      attribute :model,              Types::NonBlank
      attribute :role_prompt,        Types::NonBlank
      attribute :elicitation_prompt, Types::NonBlank
      attribute :tools,              Types::Array.of(Types::Any).default([].freeze)
      attribute :policy,             Policy.default { Policy.new }
      attribute :output_schema,      Types::Any.optional.default(nil)
    end
  end
end
```

`app/domains/re_act/services/elicitation.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  # Elicitation prompt constants (spec §4.5, §9.3).
  module Elicitation
    ZERO_BUDGET = <<~TEXT.freeze
      ELICITATION POLICY
      Budget: 0 questions. Never ask the user anything. If a required detail is
      missing, proceed with an explicit assumption and list every assumption you
      made in your final answer.
    TEXT
  end
end
```

- [ ] **Step 4: Run to verify they pass**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/policy_spec.rb spec/domains/re_act/domain/agent_config_spec.rb`
Expected: PASS (6 examples)

- [ ] **Step 5: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act --autocorrect`

```bash
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct domain: Policy, AgentConfig, ZERO_BUDGET elicitation (spec §4.4–4.5)"
```

---

### Task 7: RunOutcome + AgentResult envelope

**Files:**
- Create: `app/domains/re_act/services/domain/run_outcome.rb`
- Create: `app/domains/re_act/services/domain/agent_result.rb`
- Test: `spec/domains/re_act/domain/run_outcome_spec.rb`, `spec/domains/re_act/domain/agent_result_spec.rb`

**Interfaces:**
- Consumes: `Types`, `Errors` (Task 3).
- Produces: `ReAct::Domain::RunOutcome::Completed.new(chat_id:)`, `RunOutcome::Suspended.new(chat_id:, reason:, pending_chat_id: nil)` (reason ∈ `:awaiting_confirmation, :awaiting_input, :paused`); `ReAct::Domain::AgentResult.new(status:, message:, options: [], data: {})` with nested `AgentResult::Option.new(label:, value:)` and `#to_h` that flattens `data` and raises `Errors::ReservedKeyCollision`. EnvelopeBuilder (Task 13) and RunAgent (Tasks 14–15) consume these.

- [ ] **Step 1: Write the failing specs**

`spec/domains/re_act/domain/run_outcome_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::RunOutcome do
  it "builds Completed with the root chat id" do
    expect(described_class::Completed.new(chat_id: 7).chat_id).to eq(7)
  end

  it "builds Suspended with reason and optional pending chat" do
    suspended = described_class::Suspended.new(chat_id: 7, reason: :awaiting_input)
    expect(suspended.pending_chat_id).to be_nil

    suspended = described_class::Suspended.new(
      chat_id: 7, reason: :awaiting_confirmation, pending_chat_id: 9
    )
    expect(suspended.pending_chat_id).to eq(9)
  end

  it "rejects unknown suspension reasons" do
    expect { described_class::Suspended.new(chat_id: 7, reason: :bored) }
      .to raise_error(Dry::Struct::Error)
  end
end
```

`spec/domains/re_act/domain/agent_result_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::AgentResult do
  it "flattens data to the top level in to_h" do
    result = described_class.new(
      status: :completed, message: "done",
      data: { chat_id: 7, confidence: 0.8 }
    )
    expect(result.to_h).to eq(
      status: :completed, message: "done", options: [], chat_id: 7, confidence: 0.8
    )
  end

  it "serializes options as label/value hashes" do
    option = described_class::Option.new(label: "Approve", value: "approve")
    result = described_class.new(status: :awaiting_confirmation, message: "?", options: [option])
    expect(result.to_h[:options]).to eq([{ label: "Approve", value: "approve" }])
  end

  it "raises on reserved-key collisions — fail loudly, never overwrite (spec §10.2)" do
    result = described_class.new(status: :completed, message: "done", data: { "status" => "sneaky" })
    expect { result.to_h }.to raise_error(ReAct::Domain::Errors::ReservedKeyCollision)
  end

  it "rejects unknown statuses" do
    expect { described_class.new(status: :meditating, message: "om") }
      .to raise_error(Dry::Struct::Error)
  end
end
```

- [ ] **Step 2: Run to verify they fail**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/run_outcome_spec.rb spec/domains/re_act/domain/agent_result_spec.rb`
Expected: FAIL — uninitialized constants

- [ ] **Step 3: Implement**

`app/domains/re_act/services/domain/run_outcome.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    # In-process result ADT (spec §4.6). Suspensions are Success — the run did
    # exactly what it was told; aborts are Failure. chats.status is the durable
    # shadow of this ADT.
    module RunOutcome
      class Completed < Dry::Struct
        attribute :chat_id, Types::Strict::Integer
      end

      class Suspended < Dry::Struct
        attribute :chat_id,         Types::Strict::Integer
        attribute :reason,          Types::Strict::Symbol
          .enum(:awaiting_confirmation, :awaiting_input, :paused)
        attribute :pending_chat_id, Types::Strict::Integer.optional.default(nil)
      end
    end
  end
end
```

`app/domains/re_act/services/domain/agent_result.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    # The structured result envelope of every run (spec §10):
    # { status:, message:, options:, **data }.
    class AgentResult < Dry::Struct
      RESERVED_KEYS = %i[status message options].freeze

      class Option < Dry::Struct
        attribute :label, Types::NonBlank
        attribute :value, Types::NonBlank
      end

      attribute :status, Types::Strict::Symbol.enum(
        :completed, :failed, :awaiting_confirmation, :awaiting_input,
        :paused, :halted, :closed, :running
      )
      attribute :message, Types::Coercible::String
      attribute :options, Types::Array.of(Option).default([].freeze)
      attribute :data,    Types::Strict::Hash.default({}.freeze)

      def to_h
        collisions = data.keys.map(&:to_sym) & RESERVED_KEYS
        if collisions.any?
          raise Errors::ReservedKeyCollision, "reserved envelope keys: #{collisions.join(', ')}"
        end

        { status:, message:, options: options.map(&:to_h), **data.transform_keys(&:to_sym) }
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify they pass**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/run_outcome_spec.rb spec/domains/re_act/domain/agent_result_spec.rb`
Expected: PASS (7 examples)

- [ ] **Step 5: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act --autocorrect`

```bash
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct domain: RunOutcome ADT and AgentResult envelope (spec §4.6, §10)"
```

---

### Task 8: FailureBreaker

**Files:**
- Create: `app/domains/re_act/services/domain/failure_breaker.rb`
- Test: `spec/domains/re_act/domain/failure_breaker_spec.rb`

**Interfaces:**
- Consumes: `Trajectory` (Task 5), `Policy` (Task 6).
- Produces: `ReAct::Domain::FailureBreaker#check_run(trajectory, policy)` → `Success()` or `Failure[:circuit_open, msg]`; `#open_for?(tool_name, trajectory, policy)` → boolean. RunAgent (Task 14) injects an instance as `breaker`.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::FailureBreaker do
  subject(:breaker) { described_class.new }

  let(:policy) { ReAct::Domain::Policy.new(max_consecutive_failures: 2, tool_failure_threshold: 2) }

  def steps_mod = ReAct::Domain::Steps

  def trajectory(*steps)
    ReAct::Domain::Trajectory.new(goal: "g", depth: 0, steps:)
  end

  def failed_call(tool = "db")
    [steps_mod::Action.new(tool_name: tool),
     steps_mod::Observation.new(content: "err", success: false)]
  end

  describe "#check_run — run-level: the loop is thrashing" do
    it "stays closed under the threshold" do
      expect(breaker.check_run(trajectory(*failed_call), policy)).to be_success
    end

    it "opens at the threshold of trailing consecutive failures" do
      result = breaker.check_run(trajectory(*failed_call, *failed_call), policy)
      expect(result).to be_failure
      expect(result.failure.first).to eq(:circuit_open)
    end

    it "resets on an intervening success" do
      steps = [*failed_call, steps_mod::Action.new(tool_name: "db"),
               steps_mod::Observation.new(content: "ok"), *failed_call]
      expect(breaker.check_run(trajectory(*steps), policy)).to be_success
    end
  end

  describe "#open_for? — per-tool: disable so the model reroutes" do
    it "opens per tool at its threshold regardless of position" do
      steps = [*failed_call("db"), steps_mod::Action.new(tool_name: "web"),
               steps_mod::Observation.new(content: "ok"), *failed_call("db")]
      t = trajectory(*steps)
      expect(breaker.open_for?("db", t, policy)).to be(true)
      expect(breaker.open_for?("web", t, policy)).to be(false)
    end
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/failure_breaker_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Domain::FailureBreaker`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    # Pure domain service (spec §4.8) — failure counts are DERIVED from the
    # trajectory; the chat's messages are already the event log, so a counter
    # would be duplicate state that drifts on resume.
    class FailureBreaker
      include Dry::Monads[:result]

      # Run-level: the loop is thrashing → abort.
      def check_run(trajectory, policy)
        streak = trajectory.failure_streak
        if streak >= policy.max_consecutive_failures
          return Failure[:circuit_open, "#{streak} consecutive failures"]
        end

        Success()
      end

      # Per-tool: disable → the model reroutes (feedback, not abort).
      def open_for?(tool_name, trajectory, policy)
        trajectory.failed_count_for(tool_name) >= policy.tool_failure_threshold
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/failure_breaker_spec.rb`
Expected: PASS (4 examples)

- [ ] **Step 5: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act --autocorrect`

```bash
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct domain: trajectory-derived FailureBreaker (spec §4.8)"
```

---

### Task 9: Ports + ToolContext + tool-port shared example

**Files:**
- Create: `app/domains/re_act/services/domain/ports/tool.rb`
- Create: `app/domains/re_act/services/domain/ports/tool_context.rb`
- Create: `app/domains/re_act/services/domain/ports/chat_session.rb`
- Create: `app/domains/re_act/services/domain/ports/confirmation_gate.rb`
- Create: `app/domains/re_act/services/domain/ports/interrupt_signal.rb`
- Create: `spec/support/shared_examples/re_act_tool_port.rb`
- Test: `spec/domains/re_act/domain/ports_spec.rb`

**Interfaces:**
- Consumes: `Types` (Task 3).
- Produces: `ReAct::Domain::Ports::Tool` (methods `name`, `description`, `schema`, `confirmable?` → false, `allowed?(context)` → true, `call(context:, **args)`); `Ports::ToolContext.new(chat:, user:, agent_name:, depth:)`; `Ports::ChatSession` (`first_or_continue`, `continue`); `Ports::ConfirmationGate` (`decision(action:, tool:, policy:)`); `Ports::InterruptSignal` (`status`, `acquire` — the documented deviation). Shared example `"a ReAct tool port"` expecting `tool` and `tool_context` let-bindings. AtomicSignal (Task 11) subclasses `InterruptSignal`; RunAgent consumes all ports.

- [ ] **Step 1: Write the shared example**

`spec/support/shared_examples/re_act_tool_port.rb`:

```ruby
# frozen_string_literal: true

# LSP contract for every ReAct::Domain::Ports::Tool implementation (spec §11.1,
# §11.4) — including whole sub-agents (AgentTool, Phase 4). Expects let
# bindings: `tool` (the instance) and `tool_context` (a Ports::ToolContext).
RSpec.shared_examples "a ReAct tool port" do
  it "exposes a non-blank string name" do
    expect(tool.name).to be_a(String)
    expect(tool.name).not_to be_empty
  end

  it "exposes a non-blank string description" do
    expect(tool.description).to be_a(String)
    expect(tool.description).not_to be_empty
  end

  it "exposes a schema hash that never declares the reserved 'context' param" do
    expect(tool.schema).to be_a(Hash)
    expect(tool.schema.keys.map(&:to_s)).not_to include("context")
  end

  it "answers confirmable? with a boolean" do
    expect([true, false]).to include(tool.confirmable?)
  end

  it "answers allowed? with a boolean for a context" do
    expect([true, false]).to include(tool.allowed?(tool_context))
  end
end
```

- [ ] **Step 2: Write the failing ports spec**

`spec/domains/re_act/domain/ports_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "ReAct::Domain::Ports" do
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(
      chat: Object.new, user: Object.new, agent_name: "tester", depth: 0
    )
  end

  describe ReAct::Domain::Ports::Tool do
    subject(:tool) { described_class.new }

    it "raises NotImplementedError on the abstract methods" do
      expect { tool.name }.to raise_error(NotImplementedError)
      expect { tool.description }.to raise_error(NotImplementedError)
      expect { tool.schema }.to raise_error(NotImplementedError)
      expect { tool.call(context: tool_context) }.to raise_error(NotImplementedError)
    end

    it "defaults confirmable? to false and allowed? to true" do
      expect(tool.confirmable?).to be(false)
      expect(tool.allowed?(tool_context)).to be(true)
    end
  end

  describe "a concrete tool" do
    let(:echo_tool_class) do
      Class.new(ReAct::Domain::Ports::Tool) do
        include Dry::Monads[:result]

        def name        = "echo"
        def description = "Echoes its input back."
        def schema      = { text: { type: "string", required: true } }

        def call(context:, text:)
          Success("echo: #{text}")
        end
      end
    end
    let(:tool) { echo_tool_class.new }

    it_behaves_like "a ReAct tool port"

    it "returns Success payloads that become Observation(success: true)" do
      expect(tool.call(context: tool_context, text: "hi")).to eq(Dry::Monads::Success("echo: hi"))
    end
  end

  describe ReAct::Domain::Ports::ToolContext do
    it "requires a non-blank agent name and non-negative depth" do
      expect(tool_context.agent_name).to eq("tester")
      expect {
        ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "", depth: 0)
      }.to raise_error(Dry::Struct::Error)
    end
  end

  describe ReAct::Domain::Ports::ChatSession do
    it "declares the two-session-method boundary" do
      session = described_class.new
      expect { session.first_or_continue }.to raise_error(NotImplementedError)
      expect { session.continue }.to raise_error(NotImplementedError)
    end
  end

  describe ReAct::Domain::Ports::ConfirmationGate do
    it "declares the pure decision method" do
      expect {
        described_class.new.decision(action: nil, tool: nil, policy: nil)
      }.to raise_error(NotImplementedError)
    end
  end

  describe ReAct::Domain::Ports::InterruptSignal do
    it "declares status and acquire" do
      signal = described_class.new
      expect { signal.status }.to raise_error(NotImplementedError)
      expect { signal.acquire }.to raise_error(NotImplementedError)
    end
  end
end
```

- [ ] **Step 3: Run to verify it fails**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/ports_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Domain::Ports`

- [ ] **Step 4: Implement (one class per file)**

`app/domains/re_act/services/domain/ports/tool.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    module Ports
      # The tool port (spec §4.7). "context" is a reserved param name — never
      # declare it in a schema. Contract:
      #   Success(String|Hash)       → Observation(success: true)
      #   Failure[:tool_error, msg]  → Observation(success: false)
      class Tool
        def name         = raise NotImplementedError
        def description  = raise NotImplementedError
        def schema       = raise NotImplementedError

        # true ⇒ a human confirms each execution (spec §9.2).
        def confirmable? = false

        # Authorization: may this chat's user EVER invoke this tool? Checked
        # before the gate on every execution (spec §9.2, v2.2).
        def allowed?(_context) = true

        def call(context:, **_args) = raise NotImplementedError
      end
    end
  end
end
```

`app/domains/re_act/services/domain/ports/tool_context.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    module Ports
      # Injected by the adapter on every allowed?/call (spec §4.7). chat/user
      # are host records; the domain treats them as opaque references.
      class ToolContext < Dry::Struct
        attribute :chat,       Types::Any
        attribute :user,       Types::Any
        attribute :agent_name, Types::NonBlank
        attribute :depth,      Types::Depth
      end
    end
  end
end
```

`app/domains/re_act/services/domain/ports/chat_session.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    module Ports
      # The LLM boundary, per persisted chat (spec §4.7).
      class ChatSession
        # ask(goal) on a fresh chat, else complete.
        def first_or_continue = raise NotImplementedError

        # The loop heartbeat: one more turn.
        def continue = raise NotImplementedError
      end
    end
  end
end
```

`app/domains/re_act/services/domain/ports/confirmation_gate.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    module Ports
      class ConfirmationGate
        # :proceed | :suspend — pure (spec §4.7).
        def decision(action:, tool:, policy:) = raise NotImplementedError
      end
    end
  end
end
```

`app/domains/re_act/services/domain/ports/interrupt_signal.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Domain
    module Ports
      class InterruptSignal
        # :run | :pause | :halt | :superseded
        def status = raise NotImplementedError

        # Fence CAS at job start (spec §8.2 rule 1): Success() when this run's
        # token wins, Failure[:interrupted, msg] when a newer run holds the
        # fence. (Deviation from the §4.7 listing, which shows only #status —
        # RunAgent's acquire_fence needs a port method to call.)
        def acquire = raise NotImplementedError
      end
    end
  end
end
```

- [ ] **Step 5: Run to verify it passes**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/domain/ports_spec.rb`
Expected: PASS (13 examples)

- [ ] **Step 6: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act spec/support/shared_examples/re_act_tool_port.rb --autocorrect`

```bash
rtk git add app/domains/re_act spec/domains/re_act spec/support/shared_examples/re_act_tool_port.rb
rtk git commit -m "✨ ReAct domain: four ports, ToolContext, tool-port LSP shared example (spec §4.7)"
```

---

### Task 10: Container + Import

**Files:**
- Create: `app/domains/re_act/services/container.rb`
- Create: `app/domains/re_act/services/import.rb`
- Test: `spec/domains/re_act/container_spec.rb`

**Interfaces:**
- Consumes: `Domain::FailureBreaker` (Task 8).
- Produces: `ReAct::Container` (dry-container) with keys `breaker` (real), and `registry`, `gate`, `session_factory`, `signal_factory`, `projection` (placeholders raising `NotImplementedError` until Phase 3); `ReAct::Import` (dry-auto_inject mixin) — RunAgent (Task 14) does `include ReAct::Import[...]`.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Container do
  it "resolves the breaker to the pure domain service" do
    expect(described_class.resolve(:breaker)).to be_a(ReAct::Domain::FailureBreaker)
  end

  %i[registry gate session_factory signal_factory projection].each do |key|
    it "holds a Phase 3 placeholder for #{key}" do
      expect { described_class.resolve(key) }
        .to raise_error(NotImplementedError, /Phase 3/)
    end
  end

  it "injects through ReAct::Import with constructor override as the test seam" do
    consumer_class = Class.new do
      include ReAct::Import["breaker"]
    end
    expect(consumer_class.new.breaker).to be_a(ReAct::Domain::FailureBreaker)
    expect(consumer_class.new(breaker: :fake).breaker).to eq(:fake)
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/container_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Container`

- [ ] **Step 3: Implement**

`app/domains/re_act/services/container.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  # Wiring (spec §3): application depends on ports; adapters register here.
  # Blocks are resolved per-request (no memoization), so placeholders raise at
  # resolve time, not boot time — and only if something actually asks for them.
  class Container
    extend Dry::Container::Mixin

    register(:breaker) { Domain::FailureBreaker.new }

    register(:registry)        { raise NotImplementedError, "agent registry arrives in Phase 3" }
    register(:gate)            { raise NotImplementedError, "confirmation gates arrive in Phase 3" }
    register(:session_factory) { raise NotImplementedError, "ActsAsChatSession arrives in Phase 3" }
    register(:signal_factory)  { raise NotImplementedError, "RedisFenceSignal arrives in Phase 3" }
    register(:projection)      { raise NotImplementedError, "TrajectoryProjection arrives in Phase 3" }
  end
end
```

`app/domains/re_act/services/import.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  Import = Dry::AutoInject(Container)
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/container_spec.rb`
Expected: PASS (7 examples)

- [ ] **Step 5: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act --autocorrect`

```bash
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct: dry-container wiring with Phase 3 placeholders (spec §11.1 D)"
```

---

### Task 11: AtomicSignal (in-memory fence + intent)

**Files:**
- Create: `app/domains/re_act/services/application/signals/atomic_signal.rb`
- Test: `spec/domains/re_act/application/atomic_signal_spec.rb`

**Interfaces:**
- Consumes: `Ports::InterruptSignal` (Task 9).
- Produces: `ReAct::Application::Signals::AtomicSignal.new(run_at:, fence: Fence.new)` — `#acquire` (CAS: `Success()` or `Failure[:interrupted, "superseded"]`), `#status` (`:superseded` when a newer token holds the shared fence, else the set intent), `#pause!`/`#halt!`/`#run!`; nested `AtomicSignal::Fence` (shared between signals to simulate takeover). RunAgent specs (Tasks 14–15) drive pause/halt/supersession through this.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::Signals::AtomicSignal do
  let(:fence) { described_class::Fence.new }

  it "defaults to :run and acquires an untouched fence" do
    signal = described_class.new(run_at: 1.0, fence:)
    expect(signal.acquire).to be_success
    expect(signal.status).to eq(:run)
  end

  it "carries user intent: pause! and halt!" do
    signal = described_class.new(run_at: 1.0, fence:)
    signal.pause!
    expect(signal.status).to eq(:pause)
    signal.halt!
    expect(signal.status).to eq(:halt)
    signal.run!
    expect(signal.status).to eq(:run)
  end

  it "refuses acquisition when a newer run holds the fence (stale delivery)" do
    described_class.new(run_at: 2.0, fence:).acquire
    stale = described_class.new(run_at: 1.0, fence:)
    result = stale.acquire
    expect(result).to be_failure
    expect(result.failure).to eq([:interrupted, "superseded"])
  end

  it "reports :superseded mid-run once a newer token appears — intent is irrelevant" do
    signal = described_class.new(run_at: 1.0, fence:)
    signal.acquire
    signal.pause!
    described_class.new(run_at: 2.0, fence:).acquire
    expect(signal.status).to eq(:superseded)
  end

  it "re-acquires with an equal token (a retry keeps its original run_at, spec §8.1)" do
    described_class.new(run_at: 1.0, fence:).acquire
    expect(described_class.new(run_at: 1.0, fence:).acquire).to be_success
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/application/atomic_signal_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Application`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

module ReAct
  module Application
    module Signals
      # In-memory InterruptSignal for tests and CLI runs (spec §8.2 adapter
      # family). The fence handles TAKEOVER (newest run_at wins); the intent
      # handles USER INTENT (pause/halt) — same split as RedisFenceSignal.
      class AtomicSignal < Domain::Ports::InterruptSignal
        include Dry::Monads[:result]

        SUPERSEDED_MESSAGE = "superseded"

        attr_reader :run_at, :fence

        def initialize(run_at:, fence: Fence.new)
          super()
          @run_at = run_at
          @fence  = fence
          @intent = :run
        end

        def acquire
          return Failure[:interrupted, SUPERSEDED_MESSAGE] unless fence.propose(run_at)

          Success()
        end

        def status
          return :superseded if fence.latest > run_at

          @intent
        end

        def pause! = @intent = :pause
        def halt!  = @intent = :halt
        def run!   = @intent = :run

        # CAS token store; share one Fence between two signals to simulate a
        # newer job superseding an older one.
        class Fence
          attr_reader :latest

          def initialize = @latest = 0.0

          # Write my run_at only if >= cached (spec §8.2 rule 1).
          def propose(run_at)
            return false if run_at < @latest

            @latest = run_at
            true
          end
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/application/atomic_signal_spec.rb`
Expected: PASS (5 examples)

- [ ] **Step 5: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act --autocorrect`

```bash
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct application: AtomicSignal in-memory fence + intent (spec §8.2)"
```

---

### Task 12: Prompt slot assembly

**Files:**
- Create: `app/domains/re_act/services/application/prompt.rb`
- Test: `spec/domains/re_act/application/prompt_spec.rb`

**Interfaces:**
- Consumes: `AgentConfig` (Task 6); tool objects responding to `name`/`description` (Task 9 port).
- Produces: `ReAct::Application::Prompt.system_for(config, tools = config.tools)` → String with the five §9.1 slots in order: ROLE, REASONING, TOOLS, ELICITATION, OUTPUT.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::Prompt do
  let(:echo_tool) do
    Class.new(ReAct::Domain::Ports::Tool) do
      def name        = "echo"
      def description = "Echoes its input back."
      def schema      = {}
    end.new
  end

  def config(**overrides)
    ReAct::Domain::AgentConfig.new(
      name: "tester", description: "d", model: "m",
      role_prompt: "You are a test agent.",
      elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
      **overrides
    )
  end

  it "assembles the five slots in spec §9.1 order" do
    prompt = described_class.system_for(config, [echo_tool])
    role       = prompt.index("ROLE")
    reasoning  = prompt.index("REASONING")
    tools      = prompt.index("TOOLS")
    elicit     = prompt.index("ELICITATION POLICY")
    output     = prompt.index("OUTPUT")
    expect([role, reasoning, tools, elicit, output]).to eq([role, reasoning, tools, elicit, output].sort)
    expect(role).not_to be_nil
  end

  it "renders each tool as name: description" do
    expect(described_class.system_for(config, [echo_tool]))
      .to include("- echo: Echoes its input back.")
  end

  it "says so when there are no tools" do
    expect(described_class.system_for(config, []))
      .to include("You have no tools")
  end

  it "includes the elicitation prompt verbatim" do
    expect(described_class.system_for(config, []))
      .to include(ReAct::Elicitation::ZERO_BUDGET.strip)
  end

  it "appends the schema note only when an output schema is declared" do
    with_schema = described_class.system_for(config(output_schema: Object), [])
    expect(with_schema).to include("output schema")
    expect(described_class.system_for(config, [])).not_to include("output schema")
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/application/prompt_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Application::Prompt`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

module ReAct
  module Application
    # System prompt assembly (spec §9.1) — fixed slots, never one hand-written
    # blob. ROLE and ELICITATION come from the agent's config; REASONING and
    # OUTPUT are framework defaults; TOOLS is generated.
    class Prompt
      REASONING = <<~TEXT.freeze
        REASONING
        Work in a loop of Thought, Action, Observation. Think before acting.
        Read every observation — including failed ones — as information to
        reason about; replan or ask rather than repeating a failing approach.
      TEXT

      OUTPUT = <<~TEXT.freeze
        OUTPUT
        When the goal is achieved (or cannot be), reply with your final answer
        as plain text and call no tools. State any assumptions you made.
      TEXT

      NO_TOOLS   = "TOOLS\nYou have no tools. Reason directly and answer."
      SCHEMA_NOTE = "Your final answer must conform to the declared output schema."

      class << self
        def system_for(config, tools = config.tools)
          [
            "ROLE\n#{config.role_prompt}",
            REASONING,
            tools_slot(tools),
            config.elicitation_prompt,
            output_slot(config)
          ].map(&:strip).join("\n\n")
        end

        private

        def tools_slot(tools)
          return NO_TOOLS if tools.empty?

          "TOOLS\n#{tools.map { |tool| "- #{tool.name}: #{tool.description}" }.join("\n")}"
        end

        def output_slot(config)
          return OUTPUT unless config.output_schema

          "#{OUTPUT.strip}\n#{SCHEMA_NOTE}"
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/application/prompt_spec.rb`
Expected: PASS (5 examples)

- [ ] **Step 5: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act --autocorrect`

```bash
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct application: five-slot system prompt assembly (spec §9.1)"
```

---

### Task 13: EnvelopeBuilder

**Files:**
- Create: `app/domains/re_act/services/application/envelope_builder.rb`
- Test: `spec/domains/re_act/application/envelope_builder_spec.rb`

**Interfaces:**
- Consumes: `RunOutcome`, `AgentResult` (Task 7).
- Produces: `ReAct::Application::EnvelopeBuilder.new.call(result, chat_id:, final_answer: nil)` → `AgentResult`. Mapping per spec §10.1: `Success(Completed)` → `:completed` (message = final answer text); `Success(Suspended)` → reason status with Approve/Deny (confirmation) or Resume/Cancel (paused) options; `Failure[:closed, msg]` → `:closed`; `Failure[:interrupted, "superseded"]` → `:halted` + `reason: :superseded`; `Failure[:interrupted, msg]` → `:halted`; any other `Failure[reason, msg]` → `:failed` + `reason:`/`details:`. Constant `SUPERSEDED_MESSAGE = "superseded"` shared with RunAgent (Task 14 references `EnvelopeBuilder::SUPERSEDED_MESSAGE`).

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::EnvelopeBuilder do
  include Dry::Monads[:result]

  subject(:builder) { described_class.new }

  def outcome_mod = ReAct::Domain::RunOutcome

  it "maps Completed to :completed with the final answer as message" do
    envelope = builder.call(Success(outcome_mod::Completed.new(chat_id: 7)),
                            chat_id: 7, final_answer: "All done.").to_h
    expect(envelope).to eq(status: :completed, message: "All done.", options: [], chat_id: 7)
  end

  it "maps awaiting_confirmation to Approve/Deny options with pending chat" do
    outcome = outcome_mod::Suspended.new(chat_id: 7, reason: :awaiting_confirmation, pending_chat_id: 9)
    envelope = builder.call(Success(outcome), chat_id: 7).to_h
    expect(envelope[:status]).to eq(:awaiting_confirmation)
    expect(envelope[:options]).to eq([{ label: "Approve", value: "approve" },
                                      { label: "Deny", value: "deny" }])
    expect(envelope[:chat_id]).to eq(7)
    expect(envelope[:pending_chat_id]).to eq(9)
  end

  it "maps awaiting_input with no framework options (model-proposed arrive in Phase 4)" do
    outcome = outcome_mod::Suspended.new(chat_id: 7, reason: :awaiting_input, pending_chat_id: 7)
    expect(builder.call(Success(outcome), chat_id: 7).to_h[:options]).to eq([])
  end

  it "maps paused to Resume/Cancel options" do
    outcome = outcome_mod::Suspended.new(chat_id: 7, reason: :paused)
    envelope = builder.call(Success(outcome), chat_id: 7).to_h
    expect(envelope[:status]).to eq(:paused)
    expect(envelope[:options]).to eq([{ label: "Resume", value: "resume" },
                                      { label: "Cancel", value: "cancel" }])
    expect(envelope).not_to have_key(:pending_chat_id)
  end

  it "maps Failure[:closed] to the :closed envelope" do
    envelope = builder.call(Failure[:closed, "chat 7 is closed"], chat_id: 7).to_h
    expect(envelope[:status]).to eq(:closed)
    expect(envelope[:chat_id]).to eq(7)
  end

  it "maps a halt to :halted" do
    envelope = builder.call(Failure[:interrupted, "halted"], chat_id: 7).to_h
    expect(envelope[:status]).to eq(:halted)
    expect(envelope).not_to have_key(:reason)
  end

  it "marks a superseded halt with reason: :superseded (spec §10.1)" do
    envelope = builder.call(Failure[:interrupted, described_class::SUPERSEDED_MESSAGE], chat_id: 7).to_h
    expect(envelope[:status]).to eq(:halted)
    expect(envelope[:reason]).to eq(:superseded)
  end

  %i[llm_error circuit_open max_steps max_depth].each do |reason|
    it "maps Failure[:#{reason}] to :failed with reason and details" do
      envelope = builder.call(Failure[reason, "boom"], chat_id: 7).to_h
      expect(envelope[:status]).to eq(:failed)
      expect(envelope[:reason]).to eq(reason)
      expect(envelope[:details]).to eq("boom")
    end
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/application/envelope_builder_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Application::EnvelopeBuilder`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

module ReAct
  module Application
    # RunOutcome/Failure → AgentResult (spec §10). The envelope always speaks
    # from the root's perspective; richer suspension messages (pending tool,
    # chain) arrive with delegation in Phase 4.
    class EnvelopeBuilder
      include Dry::Monads[:result]

      Option = Domain::AgentResult::Option

      SUPERSEDED_MESSAGE = "superseded"

      APPROVE_DENY = [
        Option.new(label: "Approve", value: "approve"),
        Option.new(label: "Deny",    value: "deny")
      ].freeze

      RESUME_CANCEL = [
        Option.new(label: "Resume", value: "resume"),
        Option.new(label: "Cancel", value: "cancel")
      ].freeze

      SUSPENSION_MESSAGES = {
        awaiting_confirmation: "Awaiting confirmation",
        awaiting_input:        "Awaiting user input",
        paused:                "Run paused"
      }.freeze

      def call(result, chat_id:, final_answer: nil)
        case result
        in Success(Domain::RunOutcome::Completed => outcome)
          build(:completed, final_answer.to_s, chat_id: outcome.chat_id)
        in Success(Domain::RunOutcome::Suspended => outcome)
          suspended(outcome)
        in Failure[:closed, message]
          build(:closed, message, chat_id:)
        in Failure[:interrupted, SUPERSEDED_MESSAGE]
          build(:halted, SUPERSEDED_MESSAGE, chat_id:, reason: :superseded)
        in Failure[:interrupted, message]
          build(:halted, message, chat_id:)
        in Failure[reason, message]
          build(:failed, message, chat_id:, reason:, details: message)
        end
      end

      private

      def suspended(outcome)
        data = { chat_id: outcome.chat_id }
        data[:pending_chat_id] = outcome.pending_chat_id if outcome.pending_chat_id

        build(outcome.reason, SUSPENSION_MESSAGES.fetch(outcome.reason),
              options: options_for(outcome.reason), **data)
      end

      def options_for(reason)
        case reason
        when :awaiting_confirmation then APPROVE_DENY
        when :paused                then RESUME_CANCEL
        else [].freeze
        end
      end

      def build(status, message, options: [], **data)
        Domain::AgentResult.new(status:, message: message.to_s, options:, data:)
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/application/envelope_builder_spec.rb`
Expected: PASS (11 examples)

- [ ] **Step 5: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act --autocorrect`

```bash
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct application: EnvelopeBuilder result→envelope mapping (spec §10)"
```

---

### Task 14: RunAgent — fakes rig + terminal outcomes

**Files:**
- Create: `app/domains/re_act/services/application/run_agent.rb`
- Create: `spec/support/re_act_fakes.rb`
- Test: `spec/domains/re_act/application/run_agent_spec.rb`

**Interfaces:**
- Consumes: everything above — `Import` (Task 10), `RunOutcome`/`AgentConfig`/`Policy`/`Trajectory`/`FailureBreaker`, `AtomicSignal` (Task 11), `EnvelopeBuilder::SUPERSEDED_MESSAGE` (Task 13).
- Produces: `ReAct::Application::RunAgent.new(registry:, breaker:, gate:, session_factory:, signal_factory:, projection:)#call(chat:, run_at:, decision: nil)` → `Success(RunOutcome::Completed | Suspended) | Failure[reason, msg]`. Fakes: `ReActFakes::FakeChat` (`id`, `depth`, `goal`, `status` string, bang flips recorded in `#writes`, `#tree`, `#root`, `#reload`, `#closed?`), `ReActFakes::FakeChatSession.new(turns: [proc, ...])`, `ReActFakes::ScriptedWorld` (mutable step list + `#projection`). Task 15 reuses this file and rig unchanged.

- [ ] **Step 1: Write the fakes**

`spec/support/re_act_fakes.rb`:

```ruby
# frozen_string_literal: true

# Test doubles for the ReAct Phase 2 loop specs — no ActiveRecord. FakeChat
# mimics the §5.2 chat surface RunAgent touches; FakeChatSession is the
# scripted ChatSession; ScriptedWorld feeds the injected projection.
module ReActFakes
  class FakeChat
    STATUSES = %w[pending running blocked awaiting_confirmation awaiting_input
                  paused completed failed halted closed].freeze

    attr_accessor :status, :tree
    attr_reader :id, :depth, :goal, :writes

    def initialize(id: 1, depth: 0, goal: "test goal", status: "pending", root: nil)
      @id     = id
      @depth  = depth
      @goal   = goal
      @status = status
      @root   = root
      @writes = []
      @tree   = [self]
    end

    STATUSES.each do |name|
      define_method("#{name}!") do
        @writes << name.to_sym
        @status = name
      end
    end

    def root    = @root || self
    def reload  = self
    def closed? = status == "closed"
  end

  class FakeChatSession < ReAct::Domain::Ports::ChatSession
    include Dry::Monads[:result]

    # turns: array of procs, each returning a Result. Called once per
    # first_or_continue/continue, in order.
    def initialize(turns:)
      super()
      @turns = turns.each
    end

    def first_or_continue = next_turn
    def continue          = next_turn

    private

    def next_turn
      @turns.next.call
    rescue StopIteration
      Failure[:llm_error, "session script exhausted"]
    end
  end

  # Mutable step list the scripted turns append to; the projection reads it.
  class ScriptedWorld
    attr_reader :steps

    def initialize(goal: "test goal", depth: 0)
      @goal  = goal
      @depth = depth
      @steps = []
    end

    def projection
      world = self
      Class.new do
        define_method(:from) do |_chat|
          ReAct::Domain::Trajectory.new(goal: world.goal, depth: world.depth,
                                        steps: world.steps.dup)
        end
      end.new
    end

    attr_reader :goal, :depth
  end
end
```

- [ ] **Step 2: Write the failing spec (terminal outcomes)**

`spec/domains/re_act/application/run_agent_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::RunAgent do
  include Dry::Monads[:result]

  def steps_mod   = ReAct::Domain::Steps
  def outcome_mod = ReAct::Domain::RunOutcome

  let(:world) { ReActFakes::ScriptedWorld.new }
  let(:chat)  { ReActFakes::FakeChat.new }
  let(:fence) { ReAct::Application::Signals::AtomicSignal::Fence.new }
  let(:signal) { ReAct::Application::Signals::AtomicSignal.new(run_at: 1.0, fence:) }
  let(:policy) { ReAct::Domain::Policy.new(max_steps: 5, max_consecutive_failures: 2, max_depth: 2) }
  let(:config) do
    ReAct::Domain::AgentConfig.new(
      name: "tester", description: "d", model: "fake",
      role_prompt: "You are a test agent.",
      elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
      policy: policy
    )
  end

  let(:registry) do
    cfg = config
    Class.new { define_method(:agent_config_for) { |_chat| cfg } }.new
  end
  let(:gate) { ReAct::Domain::Ports::ConfirmationGate.new }

  def thought  = steps_mod::Thought.new(text: "hm")
  def act_step = steps_mod::Action.new(tool_name: "lookup")
  def obs(success: true) = steps_mod::Observation.new(content: success ? "ok" : "err", success:)
  def final(text = "done") = steps_mod::FinalAnswer.new(text:)

  def run_agent(session)
    described_class.new(
      registry:, breaker: ReAct::Domain::FailureBreaker.new, gate:,
      session_factory: ->(_chat, config:, gate:, signal:) { session },
      signal_factory: ->(root_chat_id:, run_at:) { signal },
      projection: world.projection
    )
  end

  def run(session_turns, decision: nil, run_at: 1.0)
    session = ReActFakes::FakeChatSession.new(turns: session_turns)
    run_agent(session).call(chat:, run_at:, decision:)
  end

  describe "completion" do
    it "runs turns until the trajectory finishes, flips completed, returns the root id" do
      result = run([
        -> { world.steps.push(thought, act_step, obs); Success() },
        -> { world.steps.push(final); Success() }
      ])
      expect(result).to eq(Success(outcome_mod::Completed.new(chat_id: chat.id)))
      expect(chat.status).to eq("completed")
      expect(chat.writes).to eq(%i[running completed])
    end

    it "completes immediately when the first turn is a final answer" do
      result = run([-> { world.steps.push(final); Success() }])
      expect(result).to be_success
      expect(chat.status).to eq("completed")
    end
  end

  describe "aborts" do
    it "fails with :llm_error when the session fails, and flips the chat failed" do
      result = run([-> { Failure[:llm_error, "boom"] }])
      expect(result).to eq(Failure[:llm_error, "boom"])
      expect(chat.status).to eq("failed")
    end

    it "fails with :max_steps when the action budget is spent" do
      turns = Array.new(5) { -> { world.steps.push(act_step, obs); Success() } }
      result = run(turns)
      expect(result).to be_failure
      expect(result.failure.first).to eq(:max_steps)
      expect(chat.status).to eq("failed")
    end

    it "fails with :circuit_open on a trailing failure streak" do
      result = run([
        -> { world.steps.push(act_step, obs(success: false), act_step, obs(success: false)); Success() }
      ])
      expect(result.failure.first).to eq(:circuit_open)
      expect(chat.status).to eq("failed")
    end

    it "fails with :max_depth before running when the chat is too deep" do
      deep_chat = ReActFakes::FakeChat.new(depth: 3)
      session = ReActFakes::FakeChatSession.new(turns: [])
      result = run_agent(session).call(chat: deep_chat, run_at: 1.0)
      expect(result.failure.first).to eq(:max_depth)
      expect(deep_chat.status).to eq("failed")
      expect(deep_chat.writes).to eq([:failed])
    end
  end

  describe "closed chats (spec v2.2)" do
    it "refuses to run with no state writes" do
      closed = ReActFakes::FakeChat.new(status: "closed")
      session = ReActFakes::FakeChatSession.new(turns: [])
      result = run_agent(session).call(chat: closed, run_at: 1.0)
      expect(result.failure.first).to eq(:closed)
      expect(closed.writes).to be_empty
      expect(closed.status).to eq("closed")
    end
  end

  describe "decision routing (Phase 4 stub)" do
    it "raises NotImplementedError when a decision is passed" do
      expect { run([], decision: "approve") }.to raise_error(NotImplementedError, /Phase 4/)
    end
  end
end
```

- [ ] **Step 3: Run to verify it fails**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/application/run_agent_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Application::RunAgent`

- [ ] **Step 4: Implement RunAgent (complete — Task 15 adds specs only)**

`app/domains/re_act/services/application/run_agent.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Application
    # THE loop (spec §6.1) — entry for root runs, resume runs, and descent
    # re-entries alike. One iteration = one session heartbeat, then the
    # checkpoints: ① fence+intent, ② budget, ③ run-level breaker, ④/⑤
    # adapter-set suspension statuses.
    class RunAgent
      include Dry::Monads[:result, :do]
      include ReAct::Import["registry", "breaker", "gate", "session_factory",
                            "signal_factory", "projection"]

      PENDING_STATUSES = %w[awaiting_confirmation awaiting_input].freeze
      # Abort reasons that flip the chat's durable status to failed (§5.2).
      FAILURE_REASONS = %i[llm_error max_steps max_depth circuit_open].freeze

      def call(chat:, run_at:, decision: nil)
        run(chat, run_at, decision).tap do |result|
          mark_failed(chat, result)
        end
      end

      private

      def run(chat, run_at, decision)
        config = registry.agent_config_for(chat)
        signal = signal_factory.call(root_chat_id: chat.root.id, run_at: run_at)

        yield ensure_open(chat)                 # closed chats never run — no writes
        yield signal.acquire                    # fence CAS: stale delivery exits silently
        yield check_depth(chat, config.policy)
        yield route_decision(chat, decision) if decision

        advance(chat, config, signal)
      end

      def advance(chat, config, signal)
        chat.running!
        session = session_factory.call(chat, config:, gate:, signal:)
        yield session.first_or_continue

        loop do
          trajectory = projection.from(chat)

          case signal.status                                        # ①
          in :superseded then return exit_superseded(chat)          # NO state writes (§8.2 rule 3)
          in :halt then chat.halted!
                        return Failure[:interrupted, "halted"]
          in :pause then chat.paused!
                         return suspended(chat, :paused)
          in :run then nil
          end

          return complete!(chat) if trajectory.finished?
          yield check_budget(trajectory, config.policy)             # ②
          yield breaker.check_run(trajectory, config.policy)        # ③

          case chat.reload.status.to_s                              # ④+⑤ set by adapters mid-heartbeat
          in "awaiting_confirmation" | "awaiting_input"
            return suspended(chat, chat.status.to_sym, pending: chat)
          in "blocked"
            pending = pending_descendant(chat)
            return suspended(chat, pending.status.to_sym, pending: pending)
          else nil
          end

          yield session.continue                                    # heartbeat: one more turn
        end
      end

      def ensure_open(chat)
        chat.root.closed? ? Failure[:closed, "chat #{chat.root.id} is closed"] : Success()
      end

      def check_depth(chat, policy)
        return Success() if chat.depth <= policy.max_depth

        Failure[:max_depth, "depth #{chat.depth} exceeds max_depth #{policy.max_depth}"]
      end

      def check_budget(trajectory, policy)
        return Success() if trajectory.action_count < policy.max_steps

        Failure[:max_steps, "#{trajectory.action_count} actions reached max_steps #{policy.max_steps}"]
      end

      def route_decision(_chat, _decision)
        raise NotImplementedError, "decision routing (§7.3 descent) arrives in Phase 4"
      end

      def complete!(chat)
        chat.completed!
        Success(Domain::RunOutcome::Completed.new(chat_id: chat.root.id))
      end

      def suspended(chat, reason, pending: nil)
        Success(Domain::RunOutcome::Suspended.new(
          chat_id: chat.root.id, reason:, pending_chat_id: pending&.id
        ))
      end

      # The loser writes no state it no longer owns — its Failure is for its
      # own logging only; the successor owns the row.
      def exit_superseded(_chat)
        Failure[:interrupted, EnvelopeBuilder::SUPERSEDED_MESSAGE]
      end

      def pending_descendant(chat)
        chat.tree.find { |candidate| PENDING_STATUSES.include?(candidate.status.to_s) }
      end

      def mark_failed(chat, result)
        return unless result.respond_to?(:failure?) && result.failure?
        return unless FAILURE_REASONS.include?(result.failure.first)

        chat.failed!
      end
    end
  end
end
```

- [ ] **Step 5: Run to verify it passes**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/application/run_agent_spec.rb`
Expected: PASS (9 examples)

- [ ] **Step 6: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act spec/support/re_act_fakes.rb --autocorrect`

```bash
rtk git add app/domains/re_act spec/domains/re_act spec/support/re_act_fakes.rb
rtk git commit -m "✨ ReAct application: RunAgent loop with terminal-outcome specs (spec §6.1)"
```

---

### Task 15: RunAgent — suspensions, signals, fence

**Files:**
- Modify: `spec/domains/re_act/application/run_agent_spec.rb` (append contexts inside the existing top-level describe — no implementation changes expected; if a spec exposes a loop bug, fix `run_agent.rb` minimally)

**Interfaces:**
- Consumes: the Task 14 rig verbatim (`world`, `chat`, `fence`, `signal`, `run`, step helpers).
- Produces: the remaining §6.3 matrix rows green.

- [ ] **Step 1: Append the failing specs**

Add inside `RSpec.describe ReAct::Application::RunAgent do ... end`, after the `"decision routing (Phase 4 stub)"` block:

```ruby
  describe "suspensions (adapter-set statuses, §9)" do
    it "returns Suspended(:awaiting_confirmation) with itself as pending" do
      result = run([
        -> { world.steps.push(thought, act_step); chat.status = "awaiting_confirmation"; Success() }
      ])
      expect(result).to eq(Success(outcome_mod::Suspended.new(
        chat_id: chat.id, reason: :awaiting_confirmation, pending_chat_id: chat.id
      )))
    end

    it "returns Suspended(:awaiting_input) when elicitation parked the chat" do
      result = run([
        -> { world.steps.push(thought, act_step); chat.status = "awaiting_input"; Success() }
      ])
      expect(result.value!.reason).to eq(:awaiting_input)
    end

    it "surfaces the pending descendant when blocked (§7.2 cascade)" do
      child = ReActFakes::FakeChat.new(id: 2, depth: 1, status: "awaiting_confirmation")
      chat.tree = [chat, child]
      result = run([
        -> { world.steps.push(thought, act_step); chat.status = "blocked"; Success() }
      ])
      expect(result).to eq(Success(outcome_mod::Suspended.new(
        chat_id: chat.id, reason: :awaiting_confirmation, pending_chat_id: child.id
      )))
    end
  end

  describe "interrupts (§8.3)" do
    it "pauses: paused status, Suspended(:paused), resumable" do
      result = run([
        -> { world.steps.push(act_step, obs); signal.pause!; Success() }
      ])
      expect(result).to eq(Success(outcome_mod::Suspended.new(chat_id: chat.id, reason: :paused)))
      expect(chat.status).to eq("paused")
    end

    it "halts: halted status, Failure[:interrupted], terminal" do
      result = run([
        -> { world.steps.push(act_step, obs); signal.halt!; Success() }
      ])
      expect(result).to eq(Failure[:interrupted, "halted"])
      expect(chat.status).to eq("halted")
    end
  end

  describe "the run_at fence (§8.2)" do
    it "exits silently on stale delivery — acquire loses, zero writes" do
      ReAct::Application::Signals::AtomicSignal.new(run_at: 2.0, fence:).acquire
      result = run([], run_at: 1.0)
      expect(result).to eq(Failure[:interrupted, "superseded"])
      expect(chat.writes).to be_empty
    end

    it "stands down mid-run when superseded — no writes after running!" do
      newer = ReAct::Application::Signals::AtomicSignal.new(run_at: 2.0, fence:)
      result = run([
        -> { world.steps.push(act_step, obs); newer.acquire; Success() }
      ])
      expect(result).to eq(Failure[:interrupted, "superseded"])
      expect(chat.writes).to eq([:running])   # nothing after the takeover
      expect(chat.status).to eq("running")    # the successor owns the row
    end
  end
```

- [ ] **Step 2: Run the whole file**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act/application/run_agent_spec.rb`
Expected: PASS (16 examples). These specs pin behavior already implemented in Task 14; a failure here means a loop bug — fix `run_agent.rb` minimally and re-run.

- [ ] **Step 3: Rubocop, then commit**

Run: `rtk proxy with-rvm bundle exec rubocop spec/domains/re_act --autocorrect`

```bash
rtk git add spec/domains/re_act/application/run_agent_spec.rb
rtk git commit -m "🧪 ReAct: pin RunAgent suspension, interrupt, and fence semantics (spec §6.3 matrix)"
```

---

### Task 16: Full verification

**Files:**
- None new. Possible small fixes anywhere under `app/domains/re_act/` or `spec/`.

- [ ] **Step 1: Run the whole ReAct suite**

Run: `rtk proxy with-rvm bundle exec rspec spec/domains/re_act`
Expected: ~90 examples, 0 failures.

- [ ] **Step 2: Confirm the domain has no forbidden dependencies**

Run: `rtk grep -rn "ActiveRecord\|RubyLLM\|Redis" app/domains/re_act/services/`
Expected: no matches (comments mentioning them are acceptable; constants are not).

- [ ] **Step 3: Rubocop the whole module**

Run: `rtk proxy with-rvm bundle exec rubocop app/domains/re_act spec/domains/re_act spec/support/re_act_fakes.rb spec/support/shared_examples/re_act_tool_port.rb`
Expected: no offenses.

- [ ] **Step 4: Confirm the rest of the app still boots and its specs are unaffected**

Run: `rtk proxy with-rvm bin/rails runner "puts ReAct::Container.resolve(:breaker).class"`
Expected: `ReAct::Domain::FailureBreaker`

- [ ] **Step 5: Update the knowledge graph**

Run: `graphify update .`

- [ ] **Step 6: Final commit (graph + any verification fixes)**

```bash
rtk git add -A
rtk git commit -m "✅ ReAct Phases 0–2 verification: suite green, dependency rule enforced"
```

---

## Self-Review Notes

- **Spec coverage:** §4.1–4.9 → Tasks 3–9; §6.1/§6.3 → Tasks 14–15; §8.2/§8.3 (in-memory) → Tasks 11, 15; §9.1 → Task 12; §9.3 (ZERO_BUDGET + required prompt) → Task 6; §10 → Tasks 7, 13; §12 Phase 0 → Task 2. Out of slice by design: §5 (persistence), §7 (delegation), §8.1 (job), §9.2 gate behavior (port only), §10.3/§10.4, §11.3.
- **Known deviations** are listed in Global Constraints and mirrored in the design doc.
- **Type consistency:** `Failure[reason, msg]` tuples everywhere (dry-monads 1.8.3 `.[]` verified); `SUPERSEDED_MESSAGE` lives on `EnvelopeBuilder`, referenced by `RunAgent` and `AtomicSignal` keeps its own equal-valued constant (they are independent adapters; the shared contract is the string, pinned by Task 15's fence specs).
