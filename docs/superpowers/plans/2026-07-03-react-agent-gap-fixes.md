# ReactAgent Gap Fixes (Slices 1 & 2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stop `Assistant::ReactAgent` from blindly retrying identical failing tool calls (gap 1), and give `Tools::QueueCustomer` structured, matchable error keys (gap 2).

**Architecture:** Gap 1 adds a `FailureBreaker` concern to ReactAgent's manually-driven ReAct loop: loop-local failure-signature tracking, break on the second identical failure, one force-finalize LLM call to narrate the error, deterministic fallback envelope if that call doesn't finalize. Gap 2 rescues `WorkingHours::InvalidConfiguration` in the tool (root cause of the "overlap" error escaping — it is NOT `ActiveRecord::RecordInvalid`) and normalizes both rescues to `{error: <symbol>, message: <string>}`, with a humanized copy added to `Orchestrator::FastPath::ERROR_MESSAGES`.

**Tech Stack:** Rails, RSpec, RubyLLM (Mistral Small via `StepAgent`), `working_hours` gem.

**Spec:** `docs/superpowers/specs/2026-07-03-react-agent-gap-fixes-design.md`

## Global Constraints

- Ruby commands MUST be prefixed `with-rvm` (RVM shell function; see repo `RVM.md`). Example: `with-rvm bundle exec rspec …`.
- **Git: repo rule overrides this plan's commit steps** — do NOT `git commit` without explicit user confirmation in the session. At each commit step: `git add` the listed files, then ask the user to confirm (or skip if they've granted blanket permission this session). Commit messages follow the gitmoji convention shown.
- No new LLM providers/models. No `ai_session` schema changes (breaker state is loop-local instance state).
- Freeze constants. Prefer symbols for hash keys.
- Run `with-rvm bin/rubocop <changed files>` before each commit; fix offenses.
- Existing test conventions (from `spec/domains/assistant/react_agent_flows_spec.rb`): `call_agent(msg)` drives a turn and returns the last assistant message's JSON content; `step_response(action, input)` / `final_answer_response(text)` build `instance_double("RubyLLM::Message")` step payloads; `step_child` fetches the StepAgent child chat.
- The pre-existing failures in `spec/domains/assistant/orchestrator_flows_spec.rb` (2 examples, unrelated) are known — do not chase them.

## File Structure

- Create: `app/domains/assistant/services/concerns/react_agent/failure_breaker.rb` — all breaker logic (tracking, threshold check, force-finalize, fallback). Mirrors the existing one-concern-per-guard pattern (`disambiguation_guard.rb`, `confirmation.rb`, …).
- Modify: `app/domains/assistant/services/react_agent.rb` — `include FailureBreaker`, `REPEAT_FAILURE_LIMIT` constant, two hook lines in `drive`.
- Modify: `app/domains/assistant/services/tools/queue_customer.rb` — the two structured rescues.
- Modify: `app/domains/assistant/services/concerns/orchestrator/fast_path.rb` — one `ERROR_MESSAGES` entry.
- Modify: `docs/assistant/react-agent-feature.md` — close §9 items 2 and 3.
- Tests: `spec/domains/assistant/react_agent_flows_spec.rb`, `spec/domains/assistant/tools/queue_customer_spec.rb`, `spec/domains/assistant/services/orchestrator_fast_path_spec.rb`.

---

### Task 1: FailureBreaker concern — trip + force-finalize happy path

**Files:**
- Create: `app/domains/assistant/services/concerns/react_agent/failure_breaker.rb`
- Modify: `app/domains/assistant/services/react_agent.rb`
- Test: `spec/domains/assistant/react_agent_flows_spec.rb`

**Interfaces:**
- Consumes (already on ReactAgent): `think(prompt)` → `StepTurn`/nil; `finalize(text)` → JSON envelope string; `envelope(status, message)` → JSON string; `close_step_chat!`; `StepTurn#action` (String), `StepTurn#action_input` (Hash), `StepTurn#final?`, `StepTurn#answer`.
- Produces (used by Tasks 2–3): `record_step_failure(step, observation)`, `repeated_failure?(step)` → bool, `break_repeated_failure(step)` → JSON envelope string, `REPEAT_FAILURE_LIMIT` (Integer, 2), prompt constant `FailureBreaker::FORCED_FINISH_SUFFIX`.

- [ ] **Step 1: Write the failing test**

Add to `spec/domains/assistant/react_agent_flows_spec.rb`, before the final `end`, a new top-level describe block (sibling of `describe "Step chat lifecycle"`):

```ruby
describe "Repeated-failure breaker" do
  let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

  after { Current.reset }

  def step_response(action, input)
    instance_double(
      "RubyLLM::Message",
      content: {"thought" => "next", "action" => action, "action_input" => input.to_json, "answer" => ""}
    )
  end

  def final_answer_response(text)
    instance_double(
      "RubyLLM::Message",
      content: {"thought" => "", "action" => "final_answer", "action_input" => "", "answer" => text}
    )
  end

  # Queues canned responses AND captures every prompt sent to the LLM so
  # examples can assert on the forced-finish instruction.
  def stub_llm(responses)
    prompts = []
    allow_any_instance_of(Assistant::Chat).to receive(:ask) do |_chat, prompt|
      prompts << prompt
      responses.shift
    end
    prompts
  end

  it "stops after the second identical failure and force-finalizes with the error" do
    allow_any_instance_of(Assistant::Tools::QueueCustomer).to receive(:call)
      .and_return({error: :provider_unavailable, provider_code: "PXXX"})

    failing_step = -> { step_response("queue_customer", {customer_code: "CXXX", provider_code: "PXXX"}) }
    prompts = stub_llm([
      failing_step.call,
      failing_step.call,
      failing_step.call,
      final_answer_response("Alice is unavailable today, so I couldn't queue Carl.")
    ])

    reply = call_agent("queue Carl for Alice")
    payload = JSON.parse(reply)

    expect(payload["status"]).to eq("done")
    expect(payload["message"]).to include("unavailable")
    # 3 step asks + 1 forced finish — well under the 8-iteration cap.
    expect(prompts.size).to eq(4)
    expect(prompts.last).to include("failed twice")
    expect(prompts.last).to include("Do NOT retry")
    expect(prompts.last).to include("provider_unavailable")
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb -e "Repeated-failure breaker"`
Expected: FAIL on the prompt-content assertions — without the breaker the loop happily executes the failing step a THIRD time and then consumes the queued `final_answer`, so `prompts.size` is coincidentally 4 and the status is `done`, but `prompts.last` is a plain `"Observation: …"` continuation containing neither "failed twice" nor "Do NOT retry". (The forced-finish prompt existing at all is what the breaker adds.)

- [ ] **Step 3: Create the concern**

Create `app/domains/assistant/services/concerns/react_agent/failure_breaker.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Repeated-failure breaker — see docs/assistant/react-agent-feature.md §9.2.
    #
    # Small models retry an identical failing tool call until the iteration
    # cap and surface the generic ITERATION_CAP_REPLY, hiding the actual
    # error from staff. This concern tracks failure signatures across the
    # loop's iterations (loop-local instance state — no ai_session writes)
    # and, once the SAME action+input has failed REPEAT_FAILURE_LIMIT times,
    # breaks the loop with one forced-finish LLM call that narrates the
    # error — falling back to a deterministic failure envelope if that call
    # itself doesn't produce a final answer.
    module FailureBreaker
      extend ActiveSupport::Concern

      FORCED_FINISH_SUFFIX = <<~PROMPT
        This exact action has now failed twice with the same error. Do NOT retry it.
        Produce final_answer explaining the problem to the staff member.
      PROMPT

      def record_step_failure(step, observation)
        return unless observation.is_a?(Hash) && observation.key?(:error)

        entry = step_failures[failure_signature(step)] ||= {count: 0, observation: nil}
        entry[:count]       += 1
        entry[:observation]  = observation
      end

      def repeated_failure?(step)
        entry = step_failures[failure_signature(step)]
        entry.present? && entry[:count] >= REPEAT_FAILURE_LIMIT
      end

      # One last LLM call to narrate the repeated error; deterministic
      # fallback (and step-chat close, matching the iteration-cap exit) when
      # that call doesn't come back as a parseable final answer.
      def break_repeated_failure(step)
        observation = step_failures[failure_signature(step)][:observation]
        final       = think("Observation: #{observation.to_json}\n#{FORCED_FINISH_SUFFIX}")
        return finalize(final.answer) if final&.final? && final.answer.present?

        close_step_chat!
        envelope(:failure, fallback_failure_message(step, observation))
      end

      def failure_signature(step)
        [step.action, step.action_input]
      end

      def step_failures
        @step_failures ||= {}
      end

      def fallback_failure_message(step, observation)
        detail = observation[:message].presence || observation[:error].to_s.tr("_", " ")
        "I couldn't complete #{step.action.tr("_", " ")} — #{detail}."
      end
    end
  end
end
```

- [ ] **Step 4: Wire into ReactAgent**

In `app/domains/assistant/services/react_agent.rb`:

(a) Add the include below the existing ones:

```ruby
    include DisambiguationGuard
    include Confirmation
    include DeskDelegation
    include StepChat
    include Interrupt
    include FailureBreaker
```

(b) Add the constant directly under `MAX_ITERATIONS = 8`:

```ruby
    MAX_ITERATIONS = 8
    # Identical action+input failures tolerated before the loop stops
    # retrying and force-finalizes — see FailureBreaker.
    REPEAT_FAILURE_LIMIT = 2
```

(c) In `drive`, add the breaker check after the `gated?` return and the recording call after `act`:

```ruby
    def drive(prompt)
      max_iterations.times do
        step = think(prompt)
        return envelope(:failure, PARSE_FAILURE_REPLY) if step.nil?
        return finalize(step.answer.presence || PARSE_FAILURE_REPLY) if step.final?
        return forced_disambiguation if needs_disambiguation?(step)
        return request_confirmation(step) if gated?(step)
        return break_repeated_failure(step) if repeated_failure?(step)

        raise_abort! if force_abort?

        observation = act(step)
        record_step_failure(step, observation)
        remember_find_matches(step, observation)
        logger.info("react_step", action: step.action, observation: observation.inspect.truncate(200))

        prompt = observation_prompt(observation)
      end

      close_step_chat!
      envelope(:failure, ITERATION_CAP_REPLY)
    end
```

- [ ] **Step 5: Run test to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb -e "Repeated-failure breaker"`
Expected: PASS (1 example)

- [ ] **Step 6: Run the full flows spec for regressions**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb spec/domains/assistant/react_agent/`
Expected: all green (54 existing examples + 1 new)

- [ ] **Step 7: Rubocop**

Run: `with-rvm bin/rubocop app/domains/assistant/services/concerns/react_agent/failure_breaker.rb app/domains/assistant/services/react_agent.rb spec/domains/assistant/react_agent_flows_spec.rb`
Expected: no NEW offenses (4 pre-existing `Style/Lambda`/`Layout/ExtraSpacing` offenses in the spec file are known — leave them).

- [ ] **Step 8: Commit (after user confirmation — see Global Constraints)**

```bash
git add app/domains/assistant/services/concerns/react_agent/failure_breaker.rb app/domains/assistant/services/react_agent.rb spec/domains/assistant/react_agent_flows_spec.rb
git commit -m "✨ ReactAgent repeated-failure breaker"
```

---

### Task 2: FailureBreaker — deterministic fallback path

**Files:**
- Modify: `app/domains/assistant/services/concerns/react_agent/failure_breaker.rb` (only if Step 2 fails — the Task 1 code already implements the fallback; this task proves it)
- Test: `spec/domains/assistant/react_agent_flows_spec.rb`

**Interfaces:**
- Consumes: everything from Task 1 (`stub_llm`, `step_response`, `break_repeated_failure` fallback branch).
- Produces: nothing new — locks the fallback contract: `{status: "failure", message: "I couldn't complete <action words> — <detail>."}` + closed step chat.

- [ ] **Step 1: Write the failing/locking test**

Add inside the `describe "Repeated-failure breaker"` block:

```ruby
it "falls back to a deterministic failure envelope when the forced finish doesn't finalize" do
  allow_any_instance_of(Assistant::Tools::QueueCustomer).to receive(:call)
    .and_return({error: :provider_unavailable, provider_code: "PXXX"})

  failing_step = -> { step_response("queue_customer", {customer_code: "CXXX", provider_code: "PXXX"}) }
  # The 4th response — the forced finish — comes back as yet another tool
  # step instead of a final_answer.
  stub_llm([failing_step.call, failing_step.call, failing_step.call, failing_step.call])

  reply = call_agent("queue Carl for Alice")
  payload = JSON.parse(reply)

  expect(payload["status"]).to eq("failure")
  expect(payload["message"]).to include("queue customer")
  expect(payload["message"]).to include("provider unavailable")
  expect(step_child.status_closed?).to be true
end
```

- [ ] **Step 2: Run test**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb -e "deterministic failure envelope"`
Expected: PASS if Task 1's fallback branch is correct. If it FAILS, fix `break_repeated_failure` / `fallback_failure_message` in the concern until green — do not weaken the assertions.

- [ ] **Step 3: Commit (after user confirmation)**

```bash
git add spec/domains/assistant/react_agent_flows_spec.rb
git commit -m "🧪 Lock FailureBreaker deterministic fallback contract"
```

---

### Task 3: FailureBreaker — non-trip guard + doc closure

**Files:**
- Test: `spec/domains/assistant/react_agent_flows_spec.rb`
- Modify: `docs/assistant/react-agent-feature.md`

**Interfaces:**
- Consumes: Task 1's helpers.
- Produces: nothing — regression guard + docs.

- [ ] **Step 1: Write the non-trip test**

Add inside `describe "Repeated-failure breaker"`:

```ruby
it "does not trip on two failures with different inputs" do
  allow_any_instance_of(Assistant::Tools::QueueCustomer).to receive(:call)
    .and_return({error: :provider_unavailable, provider_code: "PXXX"})

  prompts = stub_llm([
    step_response("queue_customer", {customer_code: "CAAA", provider_code: "PXXX"}),
    step_response("queue_customer", {customer_code: "CBBB", provider_code: "PXXX"}),
    final_answer_response("Alice is unavailable, so I couldn't queue either customer.")
  ])

  reply = call_agent("queue Carl and Dana for Alice")
  payload = JSON.parse(reply)

  expect(payload["status"]).to eq("done")
  expect(prompts.none? { |p| p.include?("failed twice") }).to be true
end
```

- [ ] **Step 2: Run the whole breaker block**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb -e "Repeated-failure breaker"`
Expected: PASS (3 examples)

- [ ] **Step 3: Close doc §9 item 2**

In `docs/assistant/react-agent-feature.md` §9 (Known gaps), replace item 2's text:

```markdown
2. ~~**No repeated-failure breaker.**~~ **Fixed.** `FailureBreaker`
   (`concerns/react_agent/failure_breaker.rb`) tracks failure signatures
   (`[action, action_input]`, exact equality) across the loop's iterations;
   once the same signature has failed `REPEAT_FAILURE_LIMIT` (2) times, the
   loop stops retrying and force-finalizes with one last LLM call that
   narrates the error — falling back to a deterministic
   `envelope(:failure, "I couldn't complete <action> — <detail>.")` (and
   closing the step chat, matching the iteration-cap exit) when that call
   doesn't come back as a final answer. Tracking is loop-local instance
   state; nothing is written to `ai_session`. Covered by the
   "Repeated-failure breaker" examples in `react_agent_flows_spec.rb`.
```

- [ ] **Step 4: Rubocop + commit (after user confirmation)**

Run: `with-rvm bin/rubocop spec/domains/assistant/react_agent_flows_spec.rb`

```bash
git add spec/domains/assistant/react_agent_flows_spec.rb docs/assistant/react-agent-feature.md
git commit -m "📝 Close react-agent gap §9.2 (repeated-failure breaker)"
```

---

### Task 4: QueueCustomer structured error rescues

**Files:**
- Modify: `app/domains/assistant/services/tools/queue_customer.rb:47-49`
- Test: `spec/domains/assistant/tools/queue_customer_spec.rb`

**Interfaces:**
- Consumes: `WorkingHours::InvalidConfiguration.new(error_code, data:)` (gem class — `StandardError` subclass; `.new(:overlap, data: {start: "09:00", finish: "17:00"})` builds the real "Invalid range … overlaps previous range" message).
- Produces: `Tools::QueueCustomer#execute` error contract used by Task 5 — `{error: :scheduling_conflict, message: String}` and `{error: :invalid, message: String}`.

- [ ] **Step 1: Check for existing assertions on the old contract**

Run: `grep -n "error" spec/domains/assistant/tools/queue_customer_spec.rb`
If any example asserts the old shape `{error: <raw validation message string>}` for `RecordInvalid`, update it in Step 2 to the new `{error: :invalid, message: …}` shape. (Consumers were checked at design time: `Orchestrator::FastPath#humanize_error` does `result[:error].to_sym` — a raw message string never matched `ERROR_MESSAGES`; `:invalid` now maps to its existing copy.)

- [ ] **Step 2: Write the failing tests**

Add to `spec/domains/assistant/tools/queue_customer_spec.rb`, inside `describe "#execute"`:

```ruby
context "error contracts" do
  let!(:carl) { create(:customer_record, name: "Carl Queue") }

  it "returns a structured scheduling_conflict for working-hours overlap errors" do
    allow_any_instance_of(Calendar::Event).to receive(:save!).and_raise(
      WorkingHours::InvalidConfiguration.new(:overlap, data: {start: "09:00", finish: "17:00"})
    )

    result = described_class.new.execute(customer_code: carl.code)

    expect(result[:error]).to eq(:scheduling_conflict)
    expect(result[:message]).to include("overlaps previous range")
  end

  it "returns a structured invalid key for validation failures" do
    allow_any_instance_of(Calendar::Event).to receive(:save!)
      .and_raise(ActiveRecord::RecordInvalid.new(Calendar::Event.new))

    result = described_class.new.execute(customer_code: carl.code)

    expect(result[:error]).to eq(:invalid)
    expect(result[:message]).to be_present
  end
end
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/queue_customer_spec.rb -e "error contracts"`
Expected: FAIL — `WorkingHours::InvalidConfiguration` currently escapes `execute` entirely (raises out of the example), and `RecordInvalid` returns the raw message as the `:error` value.

- [ ] **Step 4: Implement the rescues**

In `app/domains/assistant/services/tools/queue_customer.rb`, replace:

```ruby
      rescue ActiveRecord::RecordInvalid => e
        {error: e.to_s}
```

with:

```ruby
      rescue ActiveRecord::RecordInvalid => e
        {error: :invalid, message: e.to_s}
      rescue WorkingHours::InvalidConfiguration => e
        # Raised by the working_hours gem during queue-position/schedule
        # math (NOT a RecordInvalid) — without this rescue it escapes to
        # the caller's blanket rescue as an unmatchable generic failure.
        {error: :scheduling_conflict, message: e.message}
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/queue_customer_spec.rb`
Expected: PASS (whole file — existing examples plus the 2 new)

- [ ] **Step 6: Rubocop + commit (after user confirmation)**

Run: `with-rvm bin/rubocop app/domains/assistant/services/tools/queue_customer.rb spec/domains/assistant/tools/queue_customer_spec.rb`

```bash
git add app/domains/assistant/services/tools/queue_customer.rb spec/domains/assistant/tools/queue_customer_spec.rb
git commit -m "🐛 Structured error keys for queue_customer (scheduling_conflict, invalid)"
```

---

### Task 5: Fast-path humanization + doc closure

**Files:**
- Modify: `app/domains/assistant/services/concerns/orchestrator/fast_path.rb:15-25`
- Modify: `docs/assistant/react-agent-feature.md`
- Test: `spec/domains/assistant/services/orchestrator_fast_path_spec.rb`

**Interfaces:**
- Consumes: Task 4's `{error: :scheduling_conflict, message: …}` contract; existing spec helpers `last_assistant_payload`, top-level `let!(:cashier)`.
- Produces: `ERROR_MESSAGES[:scheduling_conflict]` copy (exact string below).

- [ ] **Step 1: Write the failing test**

Add to `spec/domains/assistant/services/orchestrator_fast_path_spec.rb`, as a sibling of `describe "missing cashier"`:

```ruby
describe "scheduling conflict" do
  let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

  it "surfaces the humanized scheduling_conflict copy" do
    allow_any_instance_of(Assistant::Tools::QueueCustomer).to receive(:call).and_return(
      {error: :scheduling_conflict, message: "Invalid range: 09:00 => 17:00 - overlaps previous range"}
    )

    described_class.new(chat: chat).call(
      message: "queue customer Bob Tan for #{alice.name} ##{alice.code}"
    )

    payload = last_assistant_payload
    expect(payload["status"]).to eq("failure")
    expect(payload["message"]).to eq("That time conflicts with the provider's schedule.")
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/services/orchestrator_fast_path_spec.rb -e "scheduling conflict"`
Expected: FAIL — `humanize_error` finds no `ERROR_MESSAGES[:scheduling_conflict]` and falls back to the raw `result[:message]` ("Invalid range: …").

- [ ] **Step 3: Add the copy**

In `app/domains/assistant/services/concerns/orchestrator/fast_path.rb`, add to `ERROR_MESSAGES` (after `already_queued:`):

```ruby
      already_queued: "That customer is already in the queue.",
      scheduling_conflict: "That time conflicts with the provider's schedule.",
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/services/orchestrator_fast_path_spec.rb`
Expected: PASS (whole file)

- [ ] **Step 5: Close doc §9 item 3**

In `docs/assistant/react-agent-feature.md` §9, replace item 3's text:

```markdown
3. ~~**`queue_customer` error contract.**~~ **Fixed.** The overlap error
   is `WorkingHours::InvalidConfiguration` (from the `working_hours` gem,
   raised during queue-position/schedule math) — NOT
   `ActiveRecord::RecordInvalid`, which is why it escaped the tool's
   rescue. The tool now rescues it into
   `{error: :scheduling_conflict, message:}`, normalizes the
   `RecordInvalid` rescue to `{error: :invalid, message:}` (the raw
   validation message used to BE the error key, unmatchable by any
   consumer), and `Orchestrator::FastPath::ERROR_MESSAGES` humanizes
   `scheduling_conflict`. No blanket rescue in the tool — everything else
   remains `act`'s responsibility.
```

- [ ] **Step 6: Rubocop + commit (after user confirmation)**

Run: `with-rvm bin/rubocop app/domains/assistant/services/concerns/orchestrator/fast_path.rb spec/domains/assistant/services/orchestrator_fast_path_spec.rb`

```bash
git add app/domains/assistant/services/concerns/orchestrator/fast_path.rb spec/domains/assistant/services/orchestrator_fast_path_spec.rb docs/assistant/react-agent-feature.md
git commit -m "✨ Humanize scheduling_conflict in fast path; close gap §9.3"
```

---

### Task 6: Full-suite verification

**Files:** none (verification only)

- [ ] **Step 1: Run the whole assistant domain**

Run: `with-rvm bundle exec rspec spec/domains/assistant/`
Expected: green except the 2 known pre-existing `orchestrator_flows_spec.rb` failures ("Add item to existing order…" and "Report / status update…"). Any OTHER failure is a regression from this plan — fix before proceeding.

- [ ] **Step 2: Run the channel spec (ReactAgent's live entry point)**

Run: `with-rvm bundle exec rspec spec/channels/assistant/chat_channel_spec.rb`
Expected: PASS

- [ ] **Step 3: Update the graph**

Run: `graphify update .`
Expected: completes without error (AST-only refresh, per repo rule after code changes).
