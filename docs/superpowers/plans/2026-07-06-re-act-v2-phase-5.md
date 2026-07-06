# ReAct v2 Phase 5 — Hardening Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver the three items spec §12 assigns to Phase 5 that remain unbuilt — `output_schema` runtime wiring (`with_schema`, `content_raw` plumbing, the reserved `message`-field convention), `ActiveSupport::Notifications` instrumentation (also closing the "host notification wiring" gap the Phase 3 plan explicitly deferred here), and elicitation contract enforcement (lint + eval) — plus a README. This is the **final phase** of the ReAct v2 module. It also closes three real bugs carried forward from the Phase 4 final review (`.superpowers/sdd/progress.md`, "NON-BLOCKING Phase 5" list): a `:pause` signal arriving mid-delegation corrupts the cascade and can crash a later resume with `ConcurrentDelegation`; `pending_descendant` crashes on `nil` instead of failing cleanly; and the resume-descent path skips the `allowed?` authorization check the normal execution path enforces.

**Architecture:** `output_schema` wiring is one line on `ActsAsChatSession` (`with_schema`) plus a read-side fix in `TrajectoryProjection` (parsed JSON lands in the already-existing but unused `content_raw` column, not `content`) and a `FinalAnswer#data` attribute carrying it through the facade into the envelope. Instrumentation wraps five existing call sites with `ActiveSupport::Notifications.instrument` — no new branching. The elicitation lint is a fourth heuristic check on `Registry.lint!`, exempting zero-budget prompts from the "options discipline" element since a policy that never asks has nothing to discipline into options. The carry-forward fixes extend `RunAgent::PENDING_STATUSES` to recognize a `paused` descendant (not just `awaiting_confirmation`/`awaiting_input`) so a pause mid-delegation cascades exactly like a confirmation does, add an `allowed?` check to `RunAgent#descend` mirroring the one `ApplyDecision#approve` already has, and replace an unguarded `pending.status.to_sym` with a clean `Failure[:invalid_state, ...]` when the invariant is violated.

**Tech Stack:** Rails 7, ruby_llm 1.14.1 (`acts_as_chat`), `ruby_llm-schema` 0.3.0, dry-monads/dry-struct/dry-types, RSpec + VCR (Mistral).

**Authority:** `docs/re_act/re_act_specification_v2.md` (spec v2.2) wins on semantics; `docs/superpowers/specs/2026-07-06-re-act-v2-phase-5-design.md` wins on packaging. Read both before starting.

## Global Constraints

- Every Ruby command through RVM: `rtk proxy with-rvm bin/rspec …`, `rtk proxy with-rvm bin/rubocop …`.
- **No git commits without explicit user confirmation in the session** (repo rule). Commit steps below are staged for when the user says go; never auto-commit.
- Freeze constant values; prefer symbols for default hash values (project CLAUDE.md).
- `domain/` stays pure: no ActiveRecord/ruby_llm/Redis/`ActiveSupport::Notifications` imports. Instrumentation lives only in `application/`, `infrastructure/`, and `jobs/` — this is why `re_act.breaker_trip` is emitted by `FailureBreaker`'s *callers* (`RunAgent`, `RubyLLMToolAdapter`), never inside `domain/failure_breaker.rb` itself.
- No schema migration this phase — `assistant_messages.content_raw` (`json` column) already exists, unused, from the Phase 3 `ruby_llm:install` generator run.
- Stage gates: the full ReAct suite (`rtk proxy with-rvm bin/rspec spec/domains/re_act`) must be green at the end of each stage (Tasks 5, 9, 12, 13, 15, 16). Existing Phase 0–4 specs are contracts: do not change their assertions except where a task explicitly says so.
- Run `rtk proxy with-rvm bin/rubocop <changed files>` at the end of every task; fix offenses.

---

## Stage 5a — `output_schema` runtime wiring

### Task 1: `FinalAnswer` carries structured data

**Files:**
- Modify: `app/domains/re_act/services/domain/steps/final_answer.rb`
- Test: `spec/domains/re_act/domain/steps_spec.rb` (extend the existing `FinalAnswer` describe block)

**Interfaces:**
- Produces: `Domain::Steps::FinalAnswer.new(text:, data: {})` — `data` defaults to a frozen empty hash. Task 2 (projection) and Task 4 (envelope) consume `.data`.

- [ ] **Step 1: Extend the failing spec**

Add inside the existing `describe ReAct::Domain::Steps::FinalAnswer do` block in `spec/domains/re_act/domain/steps_spec.rb`:

```ruby
it "defaults data to a frozen empty hash" do
  answer = described_class.new(text: "done")
  expect(answer.data).to eq({})
  expect(answer.data).to be_frozen
end

it "carries structured data alongside the text" do
  answer = described_class.new(text: "done", data: {"confidence" => 0.9})
  expect(answer.data).to eq({"confidence" => 0.9})
end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/domain/steps_spec.rb`
Expected: FAIL — `Dry::Struct::Error: unexpected keys` (for the second example) and `NoMethodError: data` (for the first).

- [ ] **Step 3: Implement**

```ruby
module ReAct
  module Domain
    module Steps
      class FinalAnswer < Dry::Struct
        attribute :text, Types::NonBlank
        attribute :data, Types::Hash.default({}.freeze)
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/domain/steps_spec.rb`
Expected: PASS (all examples, including the pre-existing "requires non-blank text").

- [ ] **Step 5: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/domain/steps/final_answer.rb
rtk git add app/domains/re_act/services/domain/steps/final_answer.rb spec/domains/re_act/domain/steps_spec.rb
rtk git commit -m "✨ ReAct 5a: FinalAnswer carries structured data"
```

---

### Task 2: `TrajectoryProjection` reads `content_raw` for schema'd finals

**Files:**
- Modify: `app/domains/re_act/services/infrastructure/persistence/trajectory_projection.rb`
- Test: `spec/domains/re_act/infrastructure/trajectory_projection_spec.rb` (extend)

**Interfaces:**
- Consumes: `Domain::Steps::FinalAnswer.new(text:, data:)` from Task 1.
- Produces: unchanged public interface (`TrajectoryProjection.from(chat)`); the last assistant message's `content_raw` (a `Hash` with string keys, present when `output_schema` was wired and the model's final turn had no tool call) now maps to a `FinalAnswer` with `text` from the `"message"` key (falling back to the raw hash's JSON when that key is absent — no raise, matching design §3.3's "a missing convention field is a model/prompt-authoring mistake, not a system fault") and `data` set to the raw hash minus `"message"`.

- [ ] **Step 1: Extend the failing spec**

Add to `spec/domains/re_act/infrastructure/trajectory_projection_spec.rb`:

```ruby
it "builds the final answer from content_raw when the schema'd turn left content blank" do
  chat.messages.create!(
    role: "assistant",
    content: nil,
    content_raw: {"message" => "Paris is ZX-99", "confidence" => 0.92}
  )

  steps = described_class.from(chat).steps
  expect(steps.map(&:class)).to eq([steps_mod::FinalAnswer])
  expect(steps.first.text).to eq("Paris is ZX-99")
  expect(steps.first.data).to eq({"confidence" => 0.92})
end

it "falls back to the raw JSON as text when the schema omits a message field" do
  chat.messages.create!(role: "assistant", content: nil, content_raw: {"confidence" => 0.5})

  final = described_class.from(chat).steps.first
  expect(final.text).to eq({"confidence" => 0.5}.to_json)
  expect(final.data).to eq({"confidence" => 0.5})
end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/trajectory_projection_spec.rb`
Expected: FAIL — both new examples return an empty `steps` array (the current `return [] if message.content.blank?` guard drops the schema'd message before the `last:` check ever runs).

- [ ] **Step 3: Implement**

Replace `assistant_steps` in `trajectory_projection.rb`:

```ruby
def assistant_steps(message, last:)
  return actions_with_thought(message) if message.tool_calls.any?
  return [final_answer_for(message)] if last && final_content?(message)
  return [] if message.content.blank?

  [Domain::Steps::Thought.new(text: message.content.to_s)]
end

def final_content?(message) = message.content.present? || message.content_raw.present?

def final_answer_for(message)
  return Domain::Steps::FinalAnswer.new(text: message.content.to_s) if message.content_raw.blank?

  raw  = message.content_raw
  text = raw["message"] || raw.to_json
  Domain::Steps::FinalAnswer.new(text: text.to_s, data: raw.except("message"))
end
```

- [ ] **Step 4: Run to verify pass, then the whole infrastructure suite**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/trajectory_projection_spec.rb`
Expected: PASS (all examples, including the 8 pre-existing ones — the "skips a blank tool-call-less assistant row" case still returns `[]` because `final_content?` is false when both `content` and `content_raw` are blank).

- [ ] **Step 5: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/infrastructure/persistence/trajectory_projection.rb
rtk git add app/domains/re_act/services/infrastructure/persistence/trajectory_projection.rb spec/domains/re_act/infrastructure/trajectory_projection_spec.rb
rtk git commit -m "✨ ReAct 5a: TrajectoryProjection reads content_raw for schema'd final answers"
```

---

### Task 3: `ActsAsChatSession` wires `with_schema`

**Files:**
- Modify: `app/domains/re_act/services/infrastructure/llm/acts_as_chat_session.rb`
- Test: `spec/domains/re_act/infrastructure/acts_as_chat_session_spec.rb` (extend)

**Interfaces:**
- Consumes: `AgentConfig#output_schema` (already exists, DSL passthrough since Phase 4c).
- Produces: no new public interface — `wire!` now calls `@chat.with_schema(...)` once, iff `output_schema` is present, mirroring the existing `needs_instructions?` guard style.

- [ ] **Step 1: Extend the failing spec**

Add inside the `describe "wiring"` block in `spec/domains/re_act/infrastructure/acts_as_chat_session_spec.rb`:

```ruby
it "wires with_schema onto the chat when the config declares an output_schema" do
  expect(chat).to receive(:with_schema).with(Object)
  described_class.new(chat:, config: config.new(output_schema: Object), gate:, signal:)
end

it "does not call with_schema when the config declares none" do
  expect(chat).not_to receive(:with_schema)
  session
end
```

(`Object` stands in for a real `RubyLLM::Schema` class here — the same placeholder-value style `prompt_spec.rb` already uses for `output_schema`; `with_schema` is stubbed, so its argument only needs to be truthy and identity-comparable.)

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/acts_as_chat_session_spec.rb`
Expected: FAIL — first example: `with_schema` never received. Second example passes trivially already (harmless, keep it as a regression pin).

- [ ] **Step 3: Implement**

In `acts_as_chat_session.rb`, add one line to `wire!`:

```ruby
def wire!
  @chat.with_instructions(Application::Prompt.system_for(@config)) if needs_instructions?
  @chat.with_schema(@config.output_schema) if @config.output_schema
  @chat.on_tool_call { |tool_call| @current_tool_call_id = tool_call.id }
  @chat.with_tools(*adapters, replace: true)
  @chat.on_end_message { |message| stamp_tool_success(message) }
end
```

- [ ] **Step 4: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/acts_as_chat_session_spec.rb`
Expected: PASS (all examples).

- [ ] **Step 5: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/infrastructure/llm/acts_as_chat_session.rb
rtk git add app/domains/re_act/services/infrastructure/llm/acts_as_chat_session.rb spec/domains/re_act/infrastructure/acts_as_chat_session_spec.rb
rtk git commit -m "✨ ReAct 5a: ActsAsChatSession wires with_schema when output_schema is declared"
```

---

### Task 4: Envelope carries `FinalAnswer#data`; prompt documents the `message` convention

**Files:**
- Modify: `app/domains/re_act/services/application/envelope_builder.rb`
- Modify: `app/domains/re_act/re_act.rb`
- Modify: `app/domains/re_act/services/application/prompt.rb`
- Test: `spec/domains/re_act/application/envelope_builder_spec.rb` (update one existing example, add one), `spec/domains/re_act/application/prompt_spec.rb` (extend), `spec/domains/re_act/facade_spec.rb` (no assertion changes expected — verify only)

**Interfaces:**
- Consumes: `Domain::Steps::FinalAnswer#text`/`#data` from Task 1/2.
- Produces: `EnvelopeBuilder#call(result, chat_id:, final_answer: nil, pending: nil)` — `final_answer` is now a `Domain::Steps::FinalAnswer` (or `nil`), not a bare `String`. Any future caller passing a raw string must wrap it: `Domain::Steps::FinalAnswer.new(text: "...")`.

- [ ] **Step 1: Update the existing envelope_builder spec call site (interface change, not a behavior change)**

In `spec/domains/re_act/application/envelope_builder_spec.rb`, replace:

```ruby
  it "maps Completed to :completed with the final answer as message" do
    envelope = builder.call(
      Success(outcome_mod::Completed.new(chat_id: 7)),
      chat_id: 7,
      final_answer: "All done."
    ).to_h
    expect(envelope).to eq(status: :completed, message: "All done.", options: [], chat_id: 7)
  end
```

with:

```ruby
  it "maps Completed to :completed with the final answer as message" do
    envelope = builder.call(
      Success(outcome_mod::Completed.new(chat_id: 7)),
      chat_id: 7,
      final_answer: ReAct::Domain::Steps::FinalAnswer.new(text: "All done.")
    ).to_h
    expect(envelope).to eq(status: :completed, message: "All done.", options: [], chat_id: 7)
  end

  it "splats a schema'd final answer's data alongside chat_id" do
    envelope = builder.call(
      Success(outcome_mod::Completed.new(chat_id: 7)),
      chat_id: 7,
      final_answer: ReAct::Domain::Steps::FinalAnswer.new(text: "Found it.", data: {"confidence" => 0.9})
    ).to_h
    expect(envelope).to eq(
      status: :completed, message: "Found it.", options: [], chat_id: 7, confidence: 0.9
    )
  end

  it "still raises ReservedKeyCollision when a schema field shadows a reserved key" do
    envelope = builder.call(
      Success(outcome_mod::Completed.new(chat_id: 7)),
      chat_id: 7,
      final_answer: ReAct::Domain::Steps::FinalAnswer.new(text: "x", data: {"status" => "sneaky"})
    )
    expect { envelope.to_h }.to raise_error(ReAct::Domain::Errors::ReservedKeyCollision)
  end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/envelope_builder_spec.rb`
Expected: FAIL — `NoMethodError: undefined method 'text' for "All done.":String` on the first example (current code calls `final_answer.to_s` on a bare string that Task's new code will call `.text` on); the two new examples fail for the same underlying reason (`build` doesn't yet splat `.data`).

- [ ] **Step 3: Implement — `EnvelopeBuilder`**

In `envelope_builder.rb`, change the `:completed` branch of `call`:

```ruby
def call(result, chat_id:, final_answer: nil, pending: nil)
  case result
  in Success(Domain::RunOutcome::Completed => outcome)
    build(:completed, final_answer&.text.to_s, chat_id: outcome.chat_id, **(final_answer&.data || {}))
  in Success(Domain::RunOutcome::Suspended => outcome)
    suspended(outcome, pending)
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
```

(Only the `:completed` branch changes; the rest of `call` and all of `private` stay as-is.)

- [ ] **Step 4: Implement — facade `final_answer_for`**

In `re_act.rb`, change the private `final_answer_for` to return the step, not `.text`:

```ruby
def final_answer_for(result, chat)
  return nil unless result.success? && result.value!.is_a?(Domain::RunOutcome::Completed)

  Container[:projection].from(chat).final_answer
end
```

(Was: `Container[:projection].from(chat).final_answer&.text` — now returns the step object itself; `EnvelopeBuilder` handles `nil`/`.text`/`.data` internally per Step 3.)

- [ ] **Step 5: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/envelope_builder_spec.rb spec/domains/re_act/facade_spec.rb`
Expected: PASS (all examples in both files — `facade_spec.rb` needs no assertion changes since its scenarios all use plain-text final answers with no `data`).

- [ ] **Step 6: Extend the failing prompt spec**

Add to `spec/domains/re_act/application/prompt_spec.rb`, replacing the existing schema-note example:

```ruby
  it "appends the schema note, including the message-field convention, only when an output schema is declared" do
    with_schema = described_class.system_for(config(output_schema: Object), [])
    expect(with_schema).to include("output schema")
    expect(with_schema).to include("`message` field")
    expect(described_class.system_for(config, [])).not_to include("output schema")
  end
```

- [ ] **Step 7: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/prompt_spec.rb`
Expected: FAIL — `expect(with_schema).to include("`message` field")` fails; current `SCHEMA_NOTE` text doesn't mention it.

- [ ] **Step 8: Implement — `Prompt::SCHEMA_NOTE`**

In `prompt.rb`:

```ruby
SCHEMA_NOTE = "Your final answer must conform to the declared output schema, " \
              "including a `message` field with your human-readable summary."
```

- [ ] **Step 9: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/prompt_spec.rb`
Expected: PASS.

- [ ] **Step 10: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/application/envelope_builder.rb app/domains/re_act/re_act.rb app/domains/re_act/services/application/prompt.rb
rtk git add app/domains/re_act/services/application/envelope_builder.rb app/domains/re_act/re_act.rb app/domains/re_act/services/application/prompt.rb spec/domains/re_act/application/envelope_builder_spec.rb spec/domains/re_act/application/prompt_spec.rb
rtk git commit -m "✨ ReAct 5a: envelope splats FinalAnswer#data, prompt documents the message-field convention"
```

---

### Task 5: `AgentTool#marshal` carries the child's structured data (spec §10.4 gap)

**Files:**
- Modify: `app/domains/re_act/services/infrastructure/tools/agent_tool.rb`
- Test: `spec/domains/re_act/infrastructure/agent_tool_spec.rb` (extend)

**Interfaces:**
- Consumes: `Domain::Steps::FinalAnswer#text`/`#data` from Task 1/2.
- Produces: `AgentTool#call` — the observation text returned on a completed delegation now includes the child's structured `data` as trailing JSON when present (spec §10.4: "`data` → JSON alongside"); unchanged (`final.text` only) when the child declared no schema.

- [ ] **Step 1: Extend the failing spec**

Add to the `describe "#call"` block in `spec/domains/re_act/infrastructure/agent_tool_spec.rb`:

```ruby
    it "marshals the child's structured data as trailing JSON alongside the message" do
      runner = lambda do |chat:, **|
        chat.messages.create!(
          role: "assistant", content: nil,
          content_raw: {"message" => "found it", "confidence" => 0.9}
        )
        completed_for(chat.id)
      end

      result = tool(runner:).call(context:, goal: "child goal")

      expect(result).to eq(Success(%(found it\n{"confidence":0.9})))
    end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/agent_tool_spec.rb`
Expected: FAIL — current `marshal` returns only `final_answer&.text.to_s`, so the result is `Success("found it")`, missing the trailing JSON.

- [ ] **Step 3: Implement**

Replace `marshal` in `agent_tool.rb`:

```ruby
def marshal(child)
  final = Container[:projection].from(child).final_answer
  return "" unless final
  return final.text if final.data.empty?

  "#{final.text}\n#{final.data.to_json}"
end
```

- [ ] **Step 4: Run to verify pass, then the whole ReAct suite (stage gate)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/agent_tool_spec.rb`
Expected: PASS (all examples, including the pre-existing "spawns the child chat..." test which still expects `Success("child answer")` — unaffected, since that child's `final.data` is empty).

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS — full suite green (Stage 5a gate).

- [ ] **Step 5: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/infrastructure/tools/agent_tool.rb
rtk git add app/domains/re_act/services/infrastructure/tools/agent_tool.rb spec/domains/re_act/infrastructure/agent_tool_spec.rb
rtk git commit -m "✨ ReAct 5a: AgentTool#marshal carries child structured data as trailing JSON (spec §10.4)"
```

---

## Stage 5b — Instrumentation via `ActiveSupport::Notifications`

### Task 6: `re_act.run` in `AgentRunJob`

**Files:**
- Modify: `app/domains/re_act/jobs/agent_run_job.rb`
- Test: `spec/domains/re_act/jobs/agent_run_job_spec.rb` (extend)

**Interfaces:**
- Produces: fires `ActiveSupport::Notifications.instrument("re_act.run", chat_id:, agent_name:, run_at:, decision:, status:)` around every `ReAct.run` call. `status` is set inside the block once the envelope is known (`ActiveSupport::Notifications.instrument` yields a mutable `payload` hash to the block for exactly this purpose).

- [ ] **Step 1: Extend the failing spec**

Add to `spec/domains/re_act/jobs/agent_run_job_spec.rb`:

```ruby
  it "fires re_act.run with the envelope status merged into the payload" do
    events = []
    ActiveSupport::Notifications.subscribe("re_act.run") { |*, payload| events << payload }

    described_class.perform_now(account.id, chat_id: chat.id, run_at: 3.0, decision: "approve")

    expect(events.size).to eq(1)
    expect(events.first).to include(
      chat_id: chat.id, agent_name: chat.agent, run_at: 3.0, decision: "approve", status: :completed
    )
  ensure
    ActiveSupport::Notifications.unsubscribe("re_act.run")
  end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/jobs/agent_run_job_spec.rb`
Expected: FAIL — `expected events.size to eq 1, got 0` (no notification fired yet).

- [ ] **Step 3: Implement**

In `agent_run_job.rb`, wrap the `ReAct.run` call:

```ruby
def perform(account_id, chat_id:, run_at:, decision: nil)
  account              = Account.find(account_id)
  organization         = account.current_tenant
  Current.account      = account
  Current.organization = organization

  organization.switch do
    chat     = Chat.find(chat_id)
    set_sentry_context(chat)
    envelope = instrument_run(chat, run_at, decision)
    clear_fence(chat, envelope)
    Rails.logger.info("[ReAct::AgentRunJob] chat=#{chat.id} status=#{envelope[:status]}")
  end
end

private

def instrument_run(chat, run_at, decision)
  ActiveSupport::Notifications.instrument(
    "re_act.run", chat_id: chat.id, agent_name: chat.agent, run_at:, decision:
  ) do |payload|
    envelope          = ReAct.run(chat:, run_at:, decision:)
    payload[:status]  = envelope[:status]
    envelope
  end
end
```

(`set_sentry_context` and `clear_fence` stay exactly as they are today, unmoved.)

- [ ] **Step 4: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/jobs/agent_run_job_spec.rb`
Expected: PASS (all examples, including the four pre-existing ones — they stub `ReAct.run` directly, which still gets called exactly once inside the instrumented block with the same keyword args).

- [ ] **Step 5: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/jobs/agent_run_job.rb
rtk git add app/domains/re_act/jobs/agent_run_job.rb spec/domains/re_act/jobs/agent_run_job_spec.rb
rtk git commit -m "✨ ReAct 5b: re_act.run instrumentation in AgentRunJob"
```

---

### Task 7: `re_act.gate` and `re_act.tool_call` in `RubyLLMToolAdapter`

**Files:**
- Modify: `app/domains/re_act/services/infrastructure/tools/ruby_llm_tool_adapter.rb`
- Test: `spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb` (extend)

**Interfaces:**
- Produces: `re_act.gate` fires on every gate check (`chat_id, tool_name, decision` — `:proceed`/`:suspend`) from `suspend?`. `re_act.tool_call` fires once per `execute_port` invocation (`chat_id, tool_name, success`) from `run_port` — including when `execute_port` raises `Timeout::Error` (the notification records the exception automatically; `success` is simply never set in that case, which is fine — subscribers see it absent).

- [ ] **Step 1: Extend the failing spec**

Add to `spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`:

```ruby
  it "fires re_act.gate with the decision on every gate check" do
    events = []
    ActiveSupport::Notifications.subscribe("re_act.gate") { |*, payload| events << payload }

    adapter.execute(city: "Paris")

    expect(events).to eq([{chat_id: chat.id, tool_name: "lookup", decision: :proceed}])
  ensure
    ActiveSupport::Notifications.unsubscribe("re_act.gate")
  end

  it "fires re_act.tool_call with success true on a successful run" do
    events = []
    ActiveSupport::Notifications.subscribe("re_act.tool_call") { |*, payload| events << payload }

    adapter.execute(city: "Paris")

    expect(events).to eq([{chat_id: chat.id, tool_name: "lookup", success: true}])
  ensure
    ActiveSupport::Notifications.unsubscribe("re_act.tool_call")
  end

  it "fires re_act.tool_call with success false on a port Failure" do
    failing = Class.new(port_class) do
      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, **_args) = Failure[:tool_error, "no rows matched"]
      # rubocop:enable Lint/UnusedMethodArgument
    end.new
    events  = []
    ActiveSupport::Notifications.subscribe("re_act.tool_call") { |*, payload| events << payload }

    adapter(failing).execute(city: "Nowhere")

    expect(events).to eq([{chat_id: chat.id, tool_name: "lookup", success: false}])
  ensure
    ActiveSupport::Notifications.unsubscribe("re_act.tool_call")
  end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`
Expected: FAIL — all three new examples see zero events.

- [ ] **Step 3: Implement**

In `ruby_llm_tool_adapter.rb`, update `suspend?` and `run_port`:

```ruby
def suspend?(args)
  action   = Domain::Steps::Action.new(tool_name: name, arguments: args)
  decision = @gate.decision(action:, tool: @port, policy: @policy)
  ActiveSupport::Notifications.instrument("re_act.gate", chat_id: @chat.id, tool_name: name, decision:)
  decision == :suspend
end
```

```ruby
def run_port(args)
  case instrumented_execute(args)
  in Success(Domain::RunOutcome::Suspended => outcome) then propagate_halt(outcome)
  in Success(payload) then success_halt(payload)
  in Failure[_, message] then failure_halt(message.to_s)
  end
rescue Timeout::Error
  failure_halt("tool '#{name}' timed out after #{@policy.step_timeout}s")
end

def instrumented_execute(args)
  ActiveSupport::Notifications.instrument("re_act.tool_call", chat_id: @chat.id, tool_name: name) do |payload|
    result           = execute_port(args)
    payload[:success] = result.success?
    result
  end
end
```

(`execute_port` itself is unchanged; `run_port` now calls the new private `instrumented_execute` instead of `execute_port` directly.)

- [ ] **Step 4: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`
Expected: PASS (all examples, including every pre-existing one — instrumenting in place changes no return values or side effects observed by those tests).

- [ ] **Step 5: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/infrastructure/tools/ruby_llm_tool_adapter.rb
rtk git add app/domains/re_act/services/infrastructure/tools/ruby_llm_tool_adapter.rb spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb
rtk git commit -m "✨ ReAct 5b: re_act.gate / re_act.tool_call instrumentation in RubyLLMToolAdapter"
```

---

### Task 8: `re_act.breaker_trip` — run-level in `RunAgent`, tool-level in `RubyLLMToolAdapter`

**Files:**
- Modify: `app/domains/re_act/services/application/run_agent.rb`
- Modify: `app/domains/re_act/services/infrastructure/tools/ruby_llm_tool_adapter.rb`
- Test: `spec/domains/re_act/application/run_agent_spec.rb` (extend), `spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb` (extend)

**Interfaces:**
- Produces: `re_act.breaker_trip` fires with `chat_id, scope: :run, tool_name: nil` when `breaker.check_run` returns `Failure[:circuit_open, ...]` in `RunAgent#advance`, and with `chat_id, scope: :tool, tool_name:` when `breaker.open_for?` returns `true` in `RubyLLMToolAdapter#breaker_open?`. `FailureBreaker` itself is untouched (Global Constraints — domain stays pure).

- [ ] **Step 1: Extend the failing run_agent spec**

Add near the existing `"fails with :circuit_open on a trailing failure streak"` example in `spec/domains/re_act/application/run_agent_spec.rb`:

```ruby
    it "fires re_act.breaker_trip at run-level when the circuit opens" do
      events = []
      ActiveSupport::Notifications.subscribe("re_act.breaker_trip") { |*, payload| events << payload }

      run(
        [
          lambda {
            world.steps.push(act_step, obs(success: false), act_step, obs(success: false))
            Success()
          }
        ]
      )

      expect(events).to eq([{chat_id: chat.id, scope: :run, tool_name: nil}])
    ensure
      ActiveSupport::Notifications.unsubscribe("re_act.breaker_trip")
    end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/run_agent_spec.rb`
Expected: FAIL — zero events captured.

- [ ] **Step 3: Implement — `RunAgent#advance`**

In `run_agent.rb`, the line `yield breaker.check_run(trajectory, config.policy)` (checkpoint ③) becomes:

```ruby
          check_result = breaker.check_run(trajectory, config.policy)
          if check_result.failure?
            ActiveSupport::Notifications.instrument(
              "re_act.breaker_trip", chat_id: chat.id, scope: :run, tool_name: nil
            )
          end
          yield check_result
```

(Replaces only that one line inside the `loop do ... end` in `advance`; every other line in the method is unchanged. Do not use `yield ActiveSupport::Notifications.instrument(...) { breaker.check_run(...) }` — dry-monads' `yield` (Do notation) expects the block's own return value to be the `Result`, and `instrument` returns whatever its block returns, so that form would actually work too, but the two-line form above is clearer about when the notification fires relative to the short-circuit and is what to implement.)

- [ ] **Step 4: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/run_agent_spec.rb`
Expected: PASS (all examples, including every pre-existing one).

- [ ] **Step 5: Extend the failing adapter spec**

Add to `spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`, near the existing `"halts with the breaker message once the tool's failures reach the threshold"` example:

```ruby
  it "fires re_act.breaker_trip at tool-level once the per-tool threshold trips" do
    2.times do |i|
      message   = chat.messages.create!(role: "assistant", content: "try #{i}")
      tool_call = message.tool_calls.create!(tool_call_id: "bt#{i}", name: "lookup", arguments: {})
      chat.messages.create!(role: "tool", content: "err", parent_tool_call: tool_call, tool_success: false)
    end
    events = []
    ActiveSupport::Notifications.subscribe("re_act.breaker_trip") { |*, payload| events << payload }

    adapter.execute(city: "Paris")

    expect(events).to eq([{chat_id: chat.id, scope: :tool, tool_name: "lookup"}])
  ensure
    ActiveSupport::Notifications.unsubscribe("re_act.breaker_trip")
  end
```

- [ ] **Step 6: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`
Expected: FAIL — zero events captured.

- [ ] **Step 7: Implement — `RubyLLMToolAdapter#breaker_open?`**

```ruby
def breaker_open?
  tripped = @breaker.open_for?(name, @projection.from(@chat), @policy)
  if tripped
    ActiveSupport::Notifications.instrument(
      "re_act.breaker_trip", chat_id: @chat.id, scope: :tool, tool_name: name
    )
  end
  tripped
end
```

- [ ] **Step 8: Run to verify pass, then the whole ReAct suite (stage gate)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`
Expected: PASS (all examples).

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS — full suite green (Stage 5b gate).

- [ ] **Step 9: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/application/run_agent.rb app/domains/re_act/services/infrastructure/tools/ruby_llm_tool_adapter.rb
rtk git add app/domains/re_act/services/application/run_agent.rb app/domains/re_act/services/infrastructure/tools/ruby_llm_tool_adapter.rb spec/domains/re_act/application/run_agent_spec.rb spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb
rtk git commit -m "✨ ReAct 5b: re_act.breaker_trip instrumentation (run-level in RunAgent, tool-level in adapter)"
```

---

### Task 9: `re_act.delegate` in `AgentTool`

**Files:**
- Modify: `app/domains/re_act/services/infrastructure/tools/agent_tool.rb`
- Test: `spec/domains/re_act/infrastructure/agent_tool_spec.rb` (extend)

**Interfaces:**
- Produces: `re_act.delegate` fires with `parent_chat_id, child_chat_id, agent_name` every time `AgentTool#call` runs (spawn or resume descent alike).

- [ ] **Step 1: Extend the failing spec**

Add to the `describe "#call"` block in `spec/domains/re_act/infrastructure/agent_tool_spec.rb`:

```ruby
    it "fires re_act.delegate when spawning the child" do
      events = []
      ActiveSupport::Notifications.subscribe("re_act.delegate") { |*, payload| events << payload }
      runner = lambda do |chat:, **|
        chat.messages.create!(role: "assistant", content: "child answer")
        completed_for(chat.id)
      end

      tool(runner:).call(context:, goal: "child goal")

      child = ReAct::Chat.find_by(spawning_tool_call_id: tool_call.id)
      expect(events).to eq([{parent_chat_id: parent.id, child_chat_id: child.id, agent_name: "ReActDemo::DemoAgent"}])
    ensure
      ActiveSupport::Notifications.unsubscribe("re_act.delegate")
    end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/agent_tool_spec.rb`
Expected: FAIL — zero events captured.

- [ ] **Step 3: Implement**

In `agent_tool.rb`, update `call`:

```ruby
def call(context:, goal:, decision: nil)
  definition = @registry.resolve(@agent_ref)
  child      = find_or_spawn(context, goal, definition)
  ActiveSupport::Notifications.instrument(
    "re_act.delegate", parent_chat_id: context.chat.id, child_chat_id: child.id, agent_name: definition.name
  )

  case runner.call(chat: child, run_at: context.run_at, decision:)
  in Success(Domain::RunOutcome::Completed) then Success(marshal(child))
  in Success(Domain::RunOutcome::Suspended => outcome) then Success(outcome)
  in Failure[reason, message] then Failure[:tool_error, "sub-agent failed (#{reason}): #{message}"]
  end
end
```

- [ ] **Step 4: Run to verify pass, then the whole ReAct suite (stage gate)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/agent_tool_spec.rb`
Expected: PASS (all examples, including "raises ConcurrentDelegation..." — that test's `find_or_spawn` raises *before* the new instrumentation line is reached, since `ensure_sequential!` runs inside `find_or_spawn`, so no event fires and no behavior changes there).

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS — full suite green (Stage 5b gate, confirmed after this final task).

- [ ] **Step 5: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/infrastructure/tools/agent_tool.rb
rtk git add app/domains/re_act/services/infrastructure/tools/agent_tool.rb spec/domains/re_act/infrastructure/agent_tool_spec.rb
rtk git commit -m "✨ ReAct 5b: re_act.delegate instrumentation in AgentTool"
```

---

## Stage 5c — Elicitation contract lint + eval

### Task 10: `Errors::MissingElicitationContract` + `Registry.ensure_elicitation_contract!`

**Files:**
- Modify: `app/domains/re_act/services/domain/errors.rb`
- Modify: `app/domains/re_act/services/agents/registry.rb`
- Test: `spec/domains/re_act/agents/registry_spec.rb` (extend the `describe ".lint!"` block)

**Interfaces:**
- Produces: `Domain::Errors::MissingElicitationContract` (new `StandardError` subclass). `Registry.lint!` now also calls a private `ensure_elicitation_contract!`, which raises that error naming the missing element(s) for any registered agent whose `elicitation_prompt` fails the heuristic check. **Zero-budget prompts** (matching `/budget:?\s*0\b/` or containing "never ask") are exempt from the "options discipline" element — see design §5.1 for why.

- [ ] **Step 1: Extend the failing registry spec**

Add a new `describe` block inside `RSpec.describe ReAct::Agents::Registry do`, after the existing `describe ".lint!"` block (reuse its `dsl_agent` helper and `after` cleanup pattern):

```ruby
  describe ".lint! — elicitation contract" do
    after { described_class.unregister("cyclic_a") }

    it "passes a zero-budget prompt lacking any mention of options" do
      dsl_agent("cyclic_a") # dsl_agent already sets ZERO_BUDGET, which has no "option" mention
      expect(described_class.lint!).to eq([])
    end

    it "raises naming the missing elements for a prompt with no assumption or budget language" do
      agent = dsl_agent("cyclic_a")
      agent.elicitation("ELICITATION POLICY\nJust ask whatever you want.")
      agent.instance_variable_set(:@config, nil)

      expect { described_class.lint! }.to raise_error(
        ReAct::Domain::Errors::MissingElicitationContract,
        /cyclic_a.*ask-vs-assume boundary.*stated budget.*options discipline/
      )
    end
  end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/registry_spec.rb`
Expected: FAIL — `NameError`/no raise on the second example (the method doesn't exist yet); first example already passes trivially (harmless, keep as a regression pin once the check exists).

- [ ] **Step 3: Implement — `Errors::MissingElicitationContract`**

In `errors.rb`, add one line:

```ruby
module ReAct
  module Domain
    module Errors
      MaxStepsExceeded             = Class.new(StandardError)
      MaxDepthExceeded             = Class.new(StandardError)
      LlmUnavailable                = Class.new(StandardError)
      ConcurrentDelegation          = Class.new(StandardError)
      ReservedKeyCollision          = Class.new(StandardError)
      MissingElicitationContract    = Class.new(StandardError)
    end
  end
end
```

- [ ] **Step 4: Implement — `Registry.ensure_elicitation_contract!`**

In `registry.rb`, add the constants and method (private section) and call it from `lint!`:

```ruby
CONTRACT_MARKERS = {
  "ask-vs-assume boundary" => /assum/,
  "ask-before-act framing" => /\bask\b/,
  "stated budget"          => /budget/
}.freeze

ZERO_BUDGET_PATTERN = /budget:?\s*0\b|never ask/.freeze
```

```ruby
def lint!
  catalog.each_value(&:config)
  ensure_no_reserved_params!
  ensure_elicitation_contract!
  cycle = detect_cycle
  Rails.logger.warn("[ReAct::Agents::Registry] sub_agent cycle: #{cycle.join(" → ")}") if cycle.any?
  cycle
end
```

```ruby
def ensure_elicitation_contract!
  catalog.each do |name, klass|
    prompt  = klass.config.elicitation_prompt.downcase
    missing = CONTRACT_MARKERS.reject { |_, pattern| prompt.match?(pattern) }.keys
    missing << "options discipline" if !prompt.match?(ZERO_BUDGET_PATTERN) && !prompt.match?(/option/)
    next if missing.empty?

    raise Errors::MissingElicitationContract,
      "agent '#{name}' elicitation prompt missing: #{missing.join(", ")}"
  end
end
```

(Place `CONTRACT_MARKERS`/`ZERO_BUDGET_PATTERN` as class-level constants alongside `DuplicateName` at the top of the class; place `ensure_elicitation_contract!` in the `private` section next to `ensure_no_reserved_params!`.)

- [ ] **Step 5: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/registry_spec.rb`
Expected: PASS (all examples, including every pre-existing `.lint!` example — `dsl_agent`'s default `ZERO_BUDGET` elicitation and the "broken"/"reserved param" fixtures are unaffected: the "broken" config never reaches `ensure_elicitation_contract!` because `catalog.each_value(&:config)` already raises `Dry::Struct::Error` first).

- [ ] **Step 6: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/domain/errors.rb app/domains/re_act/services/agents/registry.rb
rtk git add app/domains/re_act/services/domain/errors.rb app/domains/re_act/services/agents/registry.rb spec/domains/re_act/agents/registry_spec.rb
rtk git commit -m "✨ ReAct 5c: MissingElicitationContract lint check (spec §9.3 four questions)"
```

---

### Task 11: Fix `ReActDemo::AskerAgent`'s elicitation prompt (real spec §9.3 gap)

**Files:**
- Modify: `spec/support/re_act_demo.rb`

**Interfaces:**
- Consumes: `Registry.lint!` from Task 10 (this task is what makes `AskerAgent` pass it).
- No production interface change — this is a test-fixture correction.

**Context:** `AskerAgent`'s current elicitation prompt ("Ask at most ONE question, only when the target city is missing or ambiguous. Propose at most 4 options.") is missing spec §9.3 element 4 — a stated budget and its spent-budget fallback. This was verified directly against the literal text during brainstorming (it has "ask"/"option" but neither "assum" nor "budget"), so Task 10's lint would legitimately reject it. Fix the prompt itself, not the lint.

- [ ] **Step 1: Run the current registry lint against the real demo agents to confirm the failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/registry_spec.rb -e "elicitation contract"`

This only exercises the temp `dsl_agent` fixtures, not `AskerAgent` — there is no existing spec that calls `Registry.lint!` against the full real catalog including `ReActDemo::AskerAgent`, so nothing fails automatically here. Instead, verify manually:

```bash
rtk proxy with-rvm bin/rails runner '
require "rails_helper" rescue nil
load Rails.root.join("spec/support/re_act_demo.rb")
prompt = ReActDemo::AskerAgent.config.elicitation_prompt.downcase
puts "assum=#{prompt.match?(/assum/)} budget=#{prompt.match?(/budget/)}"
' -e test
```

Expected output: `assum=false budget=false` — confirming the gap before fixing it.

- [ ] **Step 2: Fix the prompt**

In `spec/support/re_act_demo.rb`, replace the `AskerAgent`'s `elicitation` call:

```ruby
    elicitation "ELICITATION POLICY\n" \
                "Ask at most ONE question, only when the target city is missing or " \
                "ambiguous. Propose at most 4 options, each with a short label; free " \
                "text is always allowed. Budget: 1 question. If already spent, proceed " \
                "with an explicit assumption and state it in your final answer."
```

(Replaces the two-line `elicitation "ELICITATION POLICY\n..."` string currently there — every other line of `AskerAgent` is unchanged.)

- [ ] **Step 3: Re-run the manual check to confirm the fix**

Run the same `bin/rails runner` snippet from Step 1.
Expected output: `assum=true budget=true`.

- [ ] **Step 4: Run the full ReAct suite to confirm nothing that depends on `AskerAgent`'s prompt text broke**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS — no existing spec asserts on `AskerAgent`'s exact elicitation string (confirmed by reading `spec/support/re_act_demo.rb`'s only consumers), so this is a safe, isolated fixture change.

- [ ] **Step 5: Commit (with user go-ahead)**

```bash
rtk git add spec/support/re_act_demo.rb
rtk git commit -m "🐛 ReAct 5c: AskerAgent elicitation prompt now states budget + assumption fallback"
```

---

### Task 12: Elicitation eval — ask vs. assume regression pin

**Files:**
- Create: `spec/domains/re_act/integration/elicitation_eval_spec.rb`
- Create (via VCR recording, see Step 4): `spec/cassettes/re_act_elicitation_eval/asks_when_the_city_is_ambiguous.yml`, `spec/cassettes/re_act_elicitation_eval/proceeds_directly_when_the_city_is_unambiguous.yml`

**Interfaces:**
- Consumes: `ReActDemo::AskerAgent` (fixed in Task 11), the existing `ReAct.spawn`/`ReAct.run` facade, existing VCR/cassette conventions from `spec/domains/re_act/integration/phase3_smoke_spec.rb` (read that file first for the exact `vcr:`/tagging pattern this codebase uses before writing this one).

- [ ] **Step 1: Read the existing smoke-spec pattern**

Run: `rtk read spec/domains/re_act/integration/phase3_smoke_spec.rb`

Match its VCR cassette tagging (`vcr: { cassette_name: "..." }` or equivalent tag-based config — copy the exact mechanism used there, do not invent a new one).

- [ ] **Step 2: Write the spec (initially will fail — no cassette yet)**

```ruby
require "rails_helper"

RSpec.describe "ReAct elicitation eval — ask vs. assume boundary (spec §11.4)" do
  let(:account) { create(:account) }

  it "asks when the city is ambiguous", vcr: {cassette_name: "re_act_elicitation_eval/asks_when_the_city_is_ambiguous"} do
    chat     = ReAct.spawn(ReActDemo::AskerAgent, goal: "find the code for the city", account:)
    envelope = ReAct.run(chat:, run_at: 1.0)

    expect(envelope[:status]).to eq(:awaiting_input)
  end

  it "proceeds directly when the city is unambiguous",
     vcr: {cassette_name: "re_act_elicitation_eval/proceeds_directly_when_the_city_is_unambiguous"} do
    chat     = ReAct.spawn(ReActDemo::AskerAgent, goal: "find the code for Paris", account:)
    envelope = ReAct.run(chat:, run_at: 1.0)

    expect(envelope[:status]).to eq(:completed)
  end
end
```

(Adjust the `vcr:` metadata key/shape to match whatever `phase3_smoke_spec.rb` actually uses, per Step 1 — the cassette *names* above are illustrative; keep them but conform the tagging syntax.)

- [ ] **Step 3: Run to verify failure (no cassette recorded yet)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/elicitation_eval_spec.rb`
Expected: FAIL — VCR error, no cassette found (or a real network call attempted and blocked).

- [ ] **Step 4: Record the cassettes against the real Mistral API**

Per this repo's CLAUDE.md convention for LLM cassette recording:

```bash
RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/elicitation_eval_spec.rb
```

This requires live Mistral API credentials configured in the test environment (same as every other `:deepseek`/Mistral-tagged spec in this suite — check `spec/domains/re_act/integration/phase3_smoke_spec.rb`'s tagging for whichever env var / VCR record mode gates this). If the recorded run doesn't produce the expected `awaiting_input`/`completed` statuses on the first try, adjust the goal wording (not the assertions) until the model's real behavior matches the ask-vs-assume boundary the prompt describes, then re-record.

- [ ] **Step 5: Run again on the recorded cassette to confirm a deterministic replay**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/elicitation_eval_spec.rb`
Expected: PASS, using the recorded cassette (no `RERECORD_CASSETTES`).

- [ ] **Step 6: Run the full ReAct suite (stage gate)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS — full suite green (Stage 5c gate).

- [ ] **Step 7: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop spec/domains/re_act/integration/elicitation_eval_spec.rb
rtk git add spec/domains/re_act/integration/elicitation_eval_spec.rb spec/cassettes/re_act_elicitation_eval
rtk git commit -m "✅ ReAct 5c: elicitation eval — ask vs. assume boundary regression pin"
```

---

## Stage 5d — README

### Task 13: `app/domains/re_act/README.md`

**Files:**
- Create: `app/domains/re_act/README.md`

**Interfaces:**
- Consumes: every public interface stabilized in Stages 5a–5c (the DSL, the envelope contract including the `message`-field convention, the five `re_act.*` events, the fixture/testing helpers).
- No code — pure documentation. Written last so every example in it reflects the actual, tested behavior.

- [ ] **Step 1: Write the README**

Create `app/domains/re_act/README.md` with these sections (per design §6 — write real, runnable examples pulled from the actual demo fixtures and this codebase's actual method signatures, not generic placeholders):

1. **What this is** — one paragraph: the ReAct loop as an application service, host-owned jobs, suspend/resume from Postgres. Link: `docs/re_act/re_act_specification_v2.md`.
2. **Defining an agent** — a minimal example using `ReAct::Agents::Base`, modeled on `spec/support/re_act_demo.rb`'s `ReActDemo::DemoAgent`:
   ```ruby
   class WeatherAgent < ReAct::Agents::Base
     agent_name  "weather"
     description "Looks up current weather for a city"
     model       "mistral-small-latest"
     role        "You are a weather assistant. Use your tools to answer."
     elicitation ReAct::Elicitation::ZERO_BUDGET
     tool WeatherLookupTool.new
     policy max_steps: 6
   end
   ```
3. **The envelope contract** — the status table from spec §10.1, the reserved keys (`status`, `message`, `options`), and the `output_schema` convention from Task 4: every declared schema must include a `message` string property; everything else flattens into the envelope's top level.
4. **Running an agent** — `ReAct.spawn(WeatherAgent, goal:, account:)` then enqueuing `ReAct::AgentRunJob.perform_later(account.id, chat_id:, run_at: Time.current.to_f)`; resuming with `decision:` and a fresh `run_at`.
5. **Instrumentation** — the five `re_act.*` events table from design §4 (event name, fired where, payload keys), with one `ActiveSupport::Notifications.subscribe` example.
6. **Testing** — point to `spec/support/re_act_fakes.rb` (fast, no-DB `RunAgent` specs), `spec/support/re_act_scripted.rb`, `spec/support/re_act_demo.rb` (live-LLM VCR fixtures), and `spec/support/shared_examples/re_act_tool_port.rb` (the `Ports::Tool` contract every tool/`AgentTool` must satisfy).

- [ ] **Step 2: Verify every code sample actually runs**

For each Ruby snippet in the README, either run it in `bin/rails runner` against the test DB or point to the exact existing spec file/line it was copied from. Do not leave a sample unverified.

- [ ] **Step 3: Run the full ReAct suite one final time (final stage gate)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS — full suite green.

- [ ] **Step 4: Commit (with user go-ahead)**

```bash
rtk git add app/domains/re_act/README.md
rtk git commit -m "📝 ReAct 5d: README — usage guide for defining, running, and instrumenting agents"
```

---

## Stage 5e — Phase 4 carry-forward fixes (spec §7.2, §9.2)

Three real bugs identified in the Phase 4 final review (`.superpowers/sdd/progress.md`,
"NON-BLOCKING Phase 5" list), traced to root cause during Phase 5 planning — not part
of the Phase 5 design doc (`docs/superpowers/specs/2026-07-06-re-act-v2-phase-5-design.md`),
sourced instead from the ledger.

**Root cause (Task 14):** `RunAgent#advance`'s checkpoint① (`case signal.status ... in
:pause`) unconditionally calls `chat.paused!` whenever the interrupt signal reads
`:pause` — even when `chat` is *already* `blocked` because a delegated child suspended
first. Overwriting `blocked` → `paused` loses the cascade's `pending_chat_id` link. On
resume, `advance` then calls `chat.complete` directly on a chat whose last tool result is
only the adapter's placeholder halt-marker text ("delegation to '...' suspended — a human
is needed upstream") — the LLM sees that placeholder as the delegation's real answer, may
plausibly retry the same delegation, and the retry's `find_or_spawn` collides with the
still-`paused` original child via `ensure_sequential!`'s `Chat::IN_FLIGHT` check
(`"paused"` is a member of `IN_FLIGHT`), raising `ConcurrentDelegation`. The fix: teach
checkpoint① to recognize "I'm already blocked" and defer to the blocked-cascade path
instead of self-pausing — which requires `PENDING_STATUSES` to recognize a `paused`
descendant so the cascade can find it, which in turn requires `pending_descendant`'s one
call site with an unguarded `pending.status.to_sym` (§ ledger item "pending_descendant
nil blowup") to fail cleanly instead of crashing when the invariant doesn't hold.

### Task 14: Pause/blocked cascade fix — `PENDING_STATUSES`, `pause_outcome`, `blocked_outcome`

**Files:**
- Modify: `app/domains/re_act/services/application/run_agent.rb`
- Test: `spec/domains/re_act/application/run_agent_spec.rb` (extend the `describe "interrupts (§8.3)"` and `describe "suspensions (adapter-set statuses, §9)"` blocks)

**Interfaces:**
- Produces: `RunAgent::PENDING_STATUSES` now includes `"paused"` alongside
  `"awaiting_confirmation"`/`"awaiting_input"`. Two new private methods,
  `pause_outcome(chat)` and `blocked_outcome(chat)`, replace the inline `:pause` and
  `"blocked"` case bodies in `advance`. `blocked_outcome` returns
  `Failure[:invalid_state, "chat #{chat.id} is blocked but no pending descendant was
  found"]` when `pending_descendant` finds nothing — `FAILURE_REASONS` gains
  `:invalid_state` so `mark_failed` flips the chat to `failed!` on this path exactly like
  the other abort reasons (this reuses `EnvelopeBuilder`'s existing generic
  `Failure[reason, message]` branch — no `EnvelopeBuilder` change needed, since anything
  not `:closed`/`:interrupted` already maps to `{status: :failed, reason:, details:
  message}`).

- [ ] **Step 1: Extend the failing spec**

Add to the `describe "suspensions (adapter-set statuses, §9)"` block in
`spec/domains/re_act/application/run_agent_spec.rb`, after the existing "surfaces the
pending descendant when blocked" example:

```ruby
    it "fails cleanly with :invalid_state instead of crashing when blocked with no qualifying descendant" do
      chat.tree = [chat] # no descendant at all — an invariant violation
      result    = run(
        [
          lambda {
            world.steps.push(act_step, obs)
            chat.status = "blocked"
            Success()
          }
        ]
      )
      expect(result.failure.first).to eq(:invalid_state)
      expect(chat.status).to eq("failed")
    end
```

Add to the `describe "interrupts (§8.3)"` block, after the existing "pauses: paused
status, Suspended(:paused), resumable" example:

```ruby
    it "defers to the blocked cascade instead of self-pausing when a descendant already paused" do
      child     = ReActFakes::FakeChat.new(id: 2, depth: 1, status: "paused")
      chat.tree = [chat, child]
      result    = run(
        [
          lambda {
            world.steps.push(act_step, obs)
            chat.status = "blocked"
            signal.pause!
            Success()
          }
        ]
      )
      expect(result).to eq(
        Success(outcome_mod::Suspended.new(chat_id: chat.id, reason: :paused, pending_chat_id: child.id))
      )
      expect(chat.status).to eq("blocked") # NOT overwritten — the child owns :paused
    end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/run_agent_spec.rb`
Expected: FAIL — the first new example raises `NoMethodError: undefined method 'status'
for nil` (the unguarded `pending.status.to_sym`); the second returns
`Success(Suspended.new(..., reason: :paused, pending_chat_id: nil))` with `chat.status ==
"paused"` (checkpoint① overwrote `blocked`), not matching the expected `pending_chat_id:
child.id` / `chat.status == "blocked"`.

- [ ] **Step 3: Implement**

In `run_agent.rb`, change `PENDING_STATUSES`:

```ruby
      PENDING_STATUSES = %w[awaiting_confirmation awaiting_input paused].freeze
```

Change `FAILURE_REASONS`:

```ruby
      FAILURE_REASONS  = %i[llm_error max_steps max_depth circuit_open invalid_state].freeze
```

In `advance`, replace the `:pause` arm of checkpoint① and the `"blocked"` arm of
checkpoint④/⑤:

```ruby
          case signal.status                                        # ①
          in :superseded then return exit_superseded(chat)          # NO state writes (§8.2 rule 3)
          in :halt then chat.halted!
                        return Failure[:interrupted, "halted"]
          in :pause then return pause_outcome(chat)
          in :run then nil
          end
```

```ruby
          case chat.reload.status.to_s                              # ④+⑤ set by adapters mid-heartbeat
          in "awaiting_confirmation" | "awaiting_input"
            return suspended(chat, chat.status.to_sym, pending: chat)
          in "blocked"
            return blocked_outcome(chat)
          else nil
          end
```

(Every other line of `advance` — including Task 8's `check_result`/`re_act.breaker_trip`
block right above checkpoint④/⑤ — is unchanged.)

Add two new private methods next to `pending_descendant`:

```ruby
      def pause_outcome(chat)
        return blocked_outcome(chat) if chat.reload.status.to_s == "blocked"

        chat.paused!
        suspended(chat, :paused)
      end

      def blocked_outcome(chat)
        pending = pending_descendant(chat)
        unless pending
          return Failure[:invalid_state, "chat #{chat.id} is blocked but no pending descendant was found"]
        end

        suspended(chat, pending.status.to_sym, pending:)
      end
```

- [ ] **Step 4: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/run_agent_spec.rb`
Expected: PASS (all examples, including every pre-existing one — in particular "pauses:
paused status..." still self-pauses unchanged, since that scenario's `chat` is never
`blocked`, so `pause_outcome` falls through to the original `chat.paused!` branch; and
"surfaces the pending descendant when blocked" still finds its
`awaiting_confirmation`-status child via the unchanged `pending_descendant` lookup).

- [ ] **Step 5: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/application/run_agent.rb
rtk git add app/domains/re_act/services/application/run_agent.rb spec/domains/re_act/application/run_agent_spec.rb
rtk git commit -m "🐛 ReAct 5e: pause defers to blocked cascade instead of stranding a mid-flight delegation"
```

---

### Task 15: `descend` re-checks `allowed?` before replaying a delegation (spec §9.2 gap)

**Files:**
- Modify: `app/domains/re_act/services/application/run_agent.rb`
- Test: `spec/domains/re_act/application/run_agent_spec.rb` (extend the `describe "route_decision (spec §7.3)"` block)

**Interfaces:**
- Consumes: `Ports::Tool#allowed?(context)` (already exists — every tool port has this,
  default `true`; `ApplyDecision#approve` already gates the *non-delegation* resume path
  on it — see `app/domains/re_act/services/application/apply_decision.rb`'s `approve`
  method for the pattern this task mirrors).
- Produces: `RunAgent#descend` now calls `port.allowed?(context)` before `port.call(...)`;
  on denial it stamps the pending marker with `"not authorized for tool '#{tool_call.name}'"`
  (`success: false`) via `decision_applier.stamp_pending`, matching the exact message
  format `RubyLLMToolAdapter#execute` and `ApplyDecision#approve` already use, and never
  invokes the port.

- [ ] **Step 1: Extend the failing spec**

Add to the `describe "route_decision (spec §7.3)"` block in
`spec/domains/re_act/application/run_agent_spec.rb`, after the existing "replays the
frozen delegation on a blocked chat and stamps the child's answer" example:

```ruby
    it "stamps a not-authorized failure without calling the port when allowed? denies (§9.2)" do
      chat.status            = "blocked"
      chat.pending_tool_call = pending_call
      denied_port            = Class.new(ReAct::Domain::Ports::Tool) do
        include Dry::Monads[:result]
        define_method(:name) { "demo" }
        def description = "d"
        def schema = {}
        def delegation? = true
        def allowed?(_context) = false
        def call(context:, goal:, decision: nil) = raise("must not be called") # rubocop:disable Lint/UnusedMethodArgument
      end.new
      stub_config_tools([denied_port])

      result = run(
        [
          lambda {
            world.steps.push(final)
            Success()
          }
        ],
        decision: "approve"
      )

      expect(applier_calls).to include(
        [:stamp, {content: "not authorized for tool 'demo'", success: false}]
      )
      expect(result).to be_success
    end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/run_agent_spec.rb`
Expected: FAIL — `RuntimeError: must not be called` (current `descend` calls `port.call`
unconditionally, with no `allowed?` gate).

- [ ] **Step 3: Implement**

In `run_agent.rb`, replace `descend`:

```ruby
      def descend(chat, decision, config, run_at)
        tool_call = chat.pending_tool_call
        port      = config.tools.find { |candidate| candidate.name == tool_call&.name }
        return Failure[:invalid_decision, "no pending delegation on chat #{chat.id}"] unless port&.delegation?

        context = descent_context(chat, tool_call, run_at)
        unless port.allowed?(context)
          return decision_applier.stamp_pending(
            chat, content: "not authorized for tool '#{tool_call.name}'", success: false
          )
        end

        case port.call(context:, goal: tool_call.arguments["goal"], decision:)
        in Success(Domain::RunOutcome::Suspended => outcome) then Success(outcome)
        in Success(payload) then decision_applier.stamp_pending(chat, content: payload.to_s, success: true)
        in Failure[_, message] then decision_applier.stamp_pending(chat, content: message.to_s, success: false)
        end
      end
```

(`descent_context` is an existing unchanged helper, now called once and reused instead of
being built inline inside the `port.call` argument list.)

- [ ] **Step 4: Run to verify pass, then the whole ReAct suite (stage gate)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/run_agent_spec.rb`
Expected: PASS (all examples, including the pre-existing "replays the frozen
delegation..." and "stamps a failure observation when the replayed child hard-fails"
tests — their `delegation_port` fixture never overrides `allowed?`, so the default `true`
lets them proceed exactly as before).

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS — full suite green (Stage 5e gate).

- [ ] **Step 5: Rubocop + commit (with user go-ahead)**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/application/run_agent.rb
rtk git add app/domains/re_act/services/application/run_agent.rb spec/domains/re_act/application/run_agent_spec.rb
rtk git commit -m "🐛 ReAct 5e: descend re-checks allowed? before replaying a delegation (spec §9.2)"
```

---

### Task 16: Phase 5 exit — full-suite confirmation

**Files:** none (verification only).

- [ ] **Step 1: Run the entire ReAct suite**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS, zero failures.

- [ ] **Step 2: Run rubocop across every file touched this phase**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act spec/domains/re_act spec/support/re_act_demo.rb
```

Expected: no offenses.

- [ ] **Step 3: Confirm no unrelated suite regressed**

Run: `rtk proxy with-rvm bin/rspec spec/domains/assistant` (or whatever the closest neighboring domain suite is, per `bin/rake`'s full-suite convention) to confirm nothing outside `re_act` was touched.

- [ ] **Step 4: Report Phase 5 complete**

Phase 5 is the final phase of `docs/re_act/re_act_specification_v2.md` §12. Note in the PR/commit summary (per `memory/project_react_v2_phase5_scope.md`) that pipelines (§7.5) and the host-app generator remain deferred until the `re_act`-based `assistant_agent` consumer exists.

---

## Spec Coverage Cross-Reference

| Design doc section | Task(s) |
|---|---|
| §3.1 `with_schema` wiring | Task 3 |
| §3.2 `FinalAnswer#data` | Task 1 |
| §3.3 projection reads `content_raw` | Task 2 |
| §3.4 facade + envelope splat `.data` | Task 4 |
| §3.5 `AgentTool#marshal` gap (spec §10.4) | Task 5 |
| §3.6 (was §3.5) prompt `SCHEMA_NOTE` | Task 4 |
| §4 instrumentation (`re_act.run`) | Task 6 |
| §4 instrumentation (`re_act.gate`, `re_act.tool_call`) | Task 7 |
| §4 instrumentation (`re_act.breaker_trip`) | Task 8 |
| §4 instrumentation (`re_act.delegate`) | Task 9 |
| §5.1 elicitation lint | Task 10 |
| §5.1 `AskerAgent` fixture fix | Task 11 |
| §5.2 elicitation eval | Task 12 |
| §6 README | Task 13 |
| §8 out-of-scope (deferred) | No tasks — intentionally |
| Ledger: pause-during-delegation `ConcurrentDelegation` crash + `pending_descendant` nil blowup | Task 14 |
| Ledger: `descend` bypasses `allowed?` on delegation tool | Task 15 |
| Phase 5 exit (full-suite confirmation) | Task 16 |
