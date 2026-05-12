# Walk-in Start Session Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** When a user says "start haircut session juan" and Juan is not in the waiting list, automatically find/create the customer, queue them, and start the session immediately.

**Architecture:** Three changes, no new files. `IntentRouter` gains a guard that prevents name-only start-session messages from being fast-pathed to Calendar (they fall through to ChatAI instead). `ChatAI`'s instructions gain a walk-in workflow rule that chains Customer → Calendar. `Calendar::ChatAgent`'s instructions gain a queue-and-start procedure so it can do both operations in one turn.

**Tech Stack:** Ruby, RSpec, RubyLLM, VCR cassettes (Mistral AI)

---

### Task 1: Guard `IntentRouter` against walk-in start-session messages

**Files:**
- Modify: `spec/ai_agents/assistant/intent_router_spec.rb`
- Modify: `app/domains/assistant/ai_agents/assistant/intent_router.rb`

The UI generates structured start-session messages with explicit `#XXXXXX` codes
(e.g. `"start a Haircut session with Joey #3Y9iM"`). Free-text walk-in messages
from users never contain these codes. The guard uses this distinction.

- [ ] **Step 1: Write the failing specs**

Open `spec/ai_agents/assistant/intent_router_spec.rb` and add two new contexts
inside `describe "#routed?"`, after the existing `"when no children have active
conversations"` context:

```ruby
context "when message is a walk-in start session (no #code present)" do
  let(:message) { "start haircut session juan" }

  before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

  it { is_expected.not_to be_routed }
end

context "when message is a structured start session (has #code present)" do
  let(:message) { "start a Haircut session with Joey #3Y9iM" }

  before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

  it { is_expected.to be_routed }
end
```

- [ ] **Step 2: Run the specs to verify the walk-in example fails**

```bash
with-rvm bin/rspec spec/ai_agents/assistant/intent_router_spec.rb -e "walk-in" -e "structured start" --format documentation
```

Expected: 1 failure — the "walk-in" example fails (`expected not to be routed`).
The "structured start session" example already passes (it is a regression guard).

- [ ] **Step 3: Add the guard to `IntentRouter`**

Open `app/domains/assistant/ai_agents/assistant/intent_router.rb`.

Replace the `routed?` method with the version below, adding `calendar_walk_in?(result.domain)` after `paused_plan?`. Pass `result.domain` directly — `@classification` is still `nil` at this point in the method (it is only assigned at the end), so we thread the domain through as a parameter.

Also add the private method `calendar_walk_in?` at the bottom of the `private` block.

```ruby
def routed?
  result = IntentClassifier.classify(@message)
  return false unless result.confident?
  return false unless MOE_TOOL_MAP.key?(result.domain)
  return false if active_conversation?
  return false if paused_plan?
  return false if calendar_walk_in?(result.domain)

  @classification = result
  true
end

private

def calendar_walk_in?(domain)
  domain == :calendar &&
    @message.match?(/\bstart\b.+\bsession\b/i) &&
    !@message.match?(/#[A-Za-z0-9]{4,}/)
end
```

- [ ] **Step 4: Run the specs to verify they pass**

```bash
with-rvm bin/rspec spec/ai_agents/assistant/intent_router_spec.rb --format documentation
```

Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add spec/ai_agents/assistant/intent_router_spec.rb \
        app/domains/assistant/ai_agents/assistant/intent_router.rb
git commit -m "feat: guard IntentRouter against walk-in start-session bypassing ChatAI"
```

---

### Task 2: Add walk-in start session workflow to `ChatAI` instructions

**Files:**
- Modify: `spec/ai_agents/assistant/chat_ai_spec.rb`
- Modify: `app/domains/assistant/ai_agents/assistant/chat_ai.rb`

- [ ] **Step 1: Write the failing spec**

Open `spec/ai_agents/assistant/chat_ai_spec.rb` and add to the `describe "instructions"` block:

```ruby
it "includes walk-in start session workflow" do
  expect(described_class.instructions).to include("Walk-in start session workflow")
end
```

- [ ] **Step 2: Run the spec to verify it fails**

```bash
with-rvm bin/rspec spec/ai_agents/assistant/chat_ai_spec.rb -e "walk-in start session workflow" --format documentation
```

Expected: FAIL — `expected to include "Walk-in start session workflow"`.

- [ ] **Step 3: Add the walk-in workflow to `ChatAI` instructions**

Open `app/domains/assistant/ai_agents/assistant/chat_ai.rb`.

Insert the following block inside the `instructions <<~PROMPT` heredoc, after the
"Start-session workflow" block and before the "Finish-session workflow" block:

```ruby
      Walk-in start session workflow (#{Customer.t(:term)} not in queue):
      When the user says "start [service] session [name]" and there is no #{Calendar.t(:queue_id)}
      (no #code) in the message and no #{Customer.t(:code)} known from conversation history,
      treat this as a walk-in — do NOT route to the Calendar sub-agent first.
      1. Call the #{Customer.t(:term)} sub-agent: "Find #{Customer.t(:term)} [name]. If not found,
         create a new #{Customer.t(:term)} with the name [name]."
         Use query_state "initialise".
      2. When the #{Customer.t(:term)} sub-agent returns "done" with a #{Customer.t(:code)},
         immediately call the Calendar sub-agent:
         "Queue [code] and immediately start a [service] session."
         Use query_state "initialise".
      3. Follow the same state-forwarding rules as the queue-by-name workflow for
         "need feedback" or "waiting confirmation" states from the #{Customer.t(:term)} sub-agent.
         IMPORTANT: When the Calendar sub-agent returns "done", the workflow is FINISHED.
         Do NOT make any further sub-agent calls — STOP and return the Calendar sub-agent's response.
```

- [ ] **Step 4: Run the spec to verify it passes**

```bash
with-rvm bin/rspec spec/ai_agents/assistant/chat_ai_spec.rb -e "instructions" --format documentation
```

Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add spec/ai_agents/assistant/chat_ai_spec.rb \
        app/domains/assistant/ai_agents/assistant/chat_ai.rb
git commit -m "feat: add walk-in start session workflow to ChatAI instructions"
```

---

### Task 3: Add queue-and-start procedure to `Calendar::ChatAgent` instructions

**Files:**
- Modify: `app/domains/calendar/ai_agents/calendar/chat_agent.rb`

There is no existing `Calendar::ChatAgent` unit spec. Add one alongside this change.

- [ ] **Step 1: Write the failing spec**

Create `spec/ai_agents/calendar/chat_agent_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::ChatAgent, type: :model do
  describe "instructions" do
    it "includes queue-and-start walk-in procedure" do
      expect(described_class.instructions).to include("Queue [code] and immediately start")
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

```bash
with-rvm bin/rspec spec/ai_agents/calendar/chat_agent_spec.rb --format documentation
```

Expected: FAIL — `expected to include "Queue [code] and immediately start"`.

- [ ] **Step 3: Add the queue-and-start procedure to `Calendar::ChatAgent` instructions**

Open `app/domains/calendar/ai_agents/calendar/chat_agent.rb`.

Insert the following block inside the `instructions <<~PROMPT` heredoc, after the
"Starting a session procedure" block and before "Finishing a session procedure":

```ruby
      Walk-in queue-and-start procedure.
      When the instruction says "Queue [code] and immediately start a [service] session":
      - Step 1: Call the Queue tool with the #{Customer.t(:code)} to enqueue the #{Customer.t(:term)}.
        Record the #{Calendar.t(:queue_id)} from the Queue tool result.
      - Step 2: Immediately call the StartSession tool with that #{Calendar.t(:queue_id)}
        and the service description.
      - Step 3: Return the StartSession result as status "done".
      - Do NOT ask for confirmation between steps.
      - Do NOT return to the user between queue and start — complete both in the same turn.
      - Do NOT call the waiting list tool to find the #{Calendar.t(:queue_id)} — use the one
        returned by the Queue tool directly.
```

- [ ] **Step 4: Run the spec to verify it passes**

```bash
with-rvm bin/rspec spec/ai_agents/calendar/chat_agent_spec.rb --format documentation
```

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add spec/ai_agents/calendar/chat_agent_spec.rb \
        app/domains/calendar/ai_agents/calendar/chat_agent.rb
git commit -m "feat: add walk-in queue-and-start procedure to Calendar::ChatAgent"
```

---

### Task 4: Write and record the LLM conversation spec for walk-in start session

**Files:**
- Modify: `spec/shared_examples/chat_ai_conversations.rb`
- Create: `spec/cassettes/assistant/chat_ai/when_conversing_with_mistral_ai/behaves_like_chat_ai_conversations/start_haircut_session/starts_the_session_for_a_new_walk_in_customer.yml` (recorded by VCR)

The skeleton test already exists at line 206 of `chat_ai_conversations.rb` with
`$pry=1` and `binding.pry` — replace it entirely.

- [ ] **Step 1: Replace the skeleton test with a proper spec**

Open `spec/shared_examples/chat_ai_conversations.rb`.

Replace the existing `"starts the session for new customer"` example (lines 206–213)
with:

```ruby
it "starts the session for a new walk-in customer", :travel_to_morning do
  env_llm_provider(:MISTRAL) do
    ask("start haircut session juan")
  end

  expect(Calendar::Event.status_in_session.count).to eq(1)
  expect(Customer::Record.browse.search_name("juan").count).to eq(1)
end
```

This verifies that:
- A session was started (one event is now `in_session`)
- A new customer named "juan" was created as part of the walk-in flow

- [ ] **Step 2: Run the spec without a cassette to confirm it's calling the real API**

```bash
RERECORD_CASSETTES=1 with-rvm bin/rspec spec/ai_agents/assistant/chat_ai_spec.rb \
  -e "starts the session for new customer" --format documentation
```

Expected: the test passes and the VCR cassette is written to:
`spec/cassettes/assistant/chat_ai/when_conversing_with_mistral_ai/behaves_like_chat_ai_conversations/start_haircut_session/starts_the_session_for_a_new_walk_in_customer.yml`

If the test fails due to LLM behaviour, inspect `chat_all_messages_and_tool_calls`
output (logged on failure) and adjust the instruction wording in Tasks 2–3, then
re-record.

- [ ] **Step 3: Run the spec with the cassette to confirm it replays cleanly**

```bash
with-rvm bin/rspec spec/ai_agents/assistant/chat_ai_spec.rb \
  -e "starts the session for new customer" --format documentation
```

Expected: PASS (using the recorded cassette).

- [ ] **Step 4: Run the full `start haircut session` context to check for regressions**

```bash
with-rvm bin/rspec spec/ai_agents/assistant/chat_ai_spec.rb \
  -e "start haircut session" --format documentation
```

Expected: all examples in the context pass.

- [ ] **Step 5: Commit**

```bash
git add spec/shared_examples/chat_ai_conversations.rb \
        "spec/cassettes/assistant/chat_ai/when_conversing_with_mistral_ai/behaves_like_chat_ai_conversations/start_haircut_session/starts_the_session_for_a_new_walk_in_customer.yml"
git commit -m "test: add and record walk-in start session LLM conversation spec"
```

---

### Task 5: Run rubocop and full suite smoke check

- [ ] **Step 1: Run rubocop on changed files**

```bash
with-rvm bundle exec rubocop \
  app/domains/assistant/ai_agents/assistant/intent_router.rb \
  app/domains/assistant/ai_agents/assistant/chat_ai.rb \
  app/domains/calendar/ai_agents/calendar/chat_agent.rb \
  spec/ai_agents/assistant/intent_router_spec.rb \
  spec/ai_agents/assistant/chat_ai_spec.rb \
  spec/ai_agents/calendar/chat_agent_spec.rb \
  spec/shared_examples/chat_ai_conversations.rb
```

Expected: no offenses. Fix any that appear before continuing.

- [ ] **Step 2: Run the full intent_router and chat_ai unit specs**

```bash
with-rvm bin/rspec \
  spec/ai_agents/assistant/intent_router_spec.rb \
  spec/ai_agents/assistant/chat_ai_spec.rb \
  spec/ai_agents/calendar/chat_agent_spec.rb \
  --format documentation
```

Expected: all pass.
