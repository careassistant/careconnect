# AI Agent Prompt & Tool Fixes — Round 3 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Apply the consolidated round-3 audit fixes (41 total: 12 Ruby + 24 prompt + 5 planner) to the AI agent pipeline so that the orchestrator, sub-agents, planning pipeline, and IntentRouter behave correctly across all known failure modes.

**Architecture:** Three layers (Ruby tool/state-machine fixes, prompt instruction edits, planner/capabilities fixes) ship in a single atomic commit on the `catalyst-ui-kit` branch. The atomic `unfullfilled` → `unfulfilled` rename is applied first so all subsequent tasks operate on the corrected spelling.

**Tech Stack:** Ruby on Rails, RSpec, FactoryBot, VCR for LLM cassettes, RuboCop, ros-apartment (multi-tenancy), ruby_llm gem, GoodJob.

**Spec source:** `docs/superpowers/specs/2026-04-26-prompt-audit-fixes-round-3-design.md`

**Branch:** `catalyst-ui-kit` (current). No new branch or worktree.

**Commit policy:** All changes staged in a single commit. Implementer does NOT auto-commit (per CLAUDE.local.md). Implementer stages files; user reviews and commits manually.

---

## Task Ordering Rationale

The atomic spelling rename (Task 1) lands first because every subsequent fix would otherwise re-introduce the old spelling in new code or test assertions. Layer 1 Ruby fixes (Tasks 2–13) come next because they include test coverage for behavior that Layer 2 prompts depend on (e.g., R7 status semantics rely on PlanExecutor branching, both Layer 1). Layer 2 prompts (Tasks 14–19) then encode the orchestrator/sub-agent behavior. Layer 3 planner fixes (Tasks 20–22) align planner/capabilities with the prompt expectations from Layer 2. VCR re-recording (Task 23) and final verification (Task 24) close out.

---

## Task 1: Atomic `unfullfilled` → `unfulfilled` rename across Ruby + prompt strings + specs

**Spec sections:** 1.9 (Ruby side) + 2.G (prompt side) — these are one atomic edit pass.

**Files affected (all containing the misspelled token):**

Run a discovery grep first to enumerate the exact set:
```sh
grep -rln 'unfullfilled' app/ spec/
```

Expected matches (verify before editing):
- `app/domains/assistant/ai_agents/assistant/base_tool.rb` (lines 16, 19, 24, 85)
- `app/domains/assistant/ai_agents/assistant/chat_ai.rb` (line 80)
- `app/domains/assistant/ai_agents/assistant/planner_tool.rb` (lines 22, 24)
- `app/domains/assistant/ai_agents/assistant/conversational_agent.rb`
- `app/domains/customer/ai_agents/customer/chat_agent.rb` (line 23)
- `app/domains/calendar/ai_agents/calendar/chat_agent/tools/queue.rb` (lines 26, 30, 32, 34, 37)
- `app/domains/calendar/ai_agents/calendar/chat_agent/tools/start_session.rb` (lines 24, 36, 42, 44, 46, 49)
- `app/domains/calendar/ai_agents/calendar/chat_agent/tools/finish_session.rb` (lines 18, 28, 36, 38)
- All five SubAgentTool files
- All RetryPlanTool files
- Any spec file asserting on `"unfullfilled"`

- [ ] **Step 1.1: Enumerate every occurrence in code**

Run:
```sh
grep -rln 'unfullfilled' app/ spec/
```
Save the full list. Every file in this list will be edited in Step 1.3.

- [ ] **Step 1.2: Enumerate every occurrence in cassettes (informational)**

Run:
```sh
grep -rln 'unfullfilled' spec/cassettes/ | head -20
```
This identifies cassettes that will need re-recording in Task 23 (do not edit cassettes by hand). Save the list.

- [ ] **Step 1.3: Apply the rename across all enumerated files**

For each file from Step 1.1, replace every occurrence of `unfullfilled` with `unfulfilled`. This is a literal string replacement — both the symbol form `:unfullfilled` and the string form `"unfullfilled"` are covered by the same single-token replacement.

Apply with a single sed or with `Edit replace_all=true` per file. Example for `base_tool.rb`:

Old token (any context): `unfullfilled`
New token: `unfulfilled`

Apply to every file from Step 1.1.

- [ ] **Step 1.4: Verify atomicity**

```sh
grep -rn 'unfullfilled' app/ spec/
```
Expected: zero output. If any matches remain, re-edit them.

- [ ] **Step 1.5: Run the Ruby suite to confirm no syntax breakage**

```sh
with-rvm bundle exec rspec --fail-fast spec/ai_agents/assistant/base_tool_spec.rb 2>&1 | head -50
```

Expected: tests run (may fail on assertion content if old specs assert on the old spelling — that's expected and addressed by Step 1.3 if the spec files were enumerated). The point is to confirm Ruby loads and parses cleanly.

- [ ] **Step 1.6: Stage**

```sh
git add app/ spec/
git status
```

Do NOT commit. Move on to Task 2.

---

## Task 2: Register `VoidOrder` in Commerce tools array (Spec 1.1)

**Files:**
- Modify: `app/domains/commerce/ai_agents/commerce/chat_agent/tools.rb`
- Test: `spec/ai_agents/commerce/chat_agent/tools_spec.rb` (or equivalent — check actual path; tools.rb is a concern, not a class, so the spec may live elsewhere)

- [ ] **Step 2.1: Locate the existing tools spec**

```sh
find spec/ -path '*commerce*tools*' -name '*_spec.rb'
```

If a tools_spec.rb exists, extend it. If not, the assertion lives in `spec/ai_agents/commerce/chat_agent_spec.rb` — search for "tools" and add an assertion there:

```sh
grep -n "tools" spec/ai_agents/commerce/chat_agent_spec.rb
```

- [ ] **Step 2.2: Write the failing test**

In the appropriate spec file, add:

```ruby
describe "tools registration" do
  it "includes VoidOrder in the Commerce ChatAgent tools array" do
    chat = create(:assistant_chat)  # or use the factory used elsewhere in this spec
    agent = Commerce::ChatAgent.find_or_create_by!(parent: chat, account: chat.account)
    tool_classes = agent.send(:tools).map(&:class)
    expect(tool_classes).to include(Commerce::ChatAgent::Tools::VoidOrder)
  end
end
```

If the test setup pattern in this file differs, mirror that pattern.

- [ ] **Step 2.3: Run the test to verify it fails**

```sh
with-rvm bundle exec rspec spec/ai_agents/commerce/chat_agent_spec.rb -e "VoidOrder"
```

Expected: FAIL with `expected ... to include Commerce::ChatAgent::Tools::VoidOrder`

- [ ] **Step 2.4: Apply the fix**

Edit `app/domains/commerce/ai_agents/commerce/chat_agent/tools.rb`:

Old:
```ruby
tools do
  [
    AddLineItem.new(chat: chat),
    VoidLineItem.new(chat: chat),
    FinalizeCheckout.new(chat: chat)
  ]
end
```

New:
```ruby
tools do
  [
    AddLineItem.new(chat: chat),
    VoidLineItem.new(chat: chat),
    FinalizeCheckout.new(chat: chat),
    VoidOrder.new(chat: chat)
  ]
end
```

- [ ] **Step 2.5: Run the test to verify it passes**

```sh
with-rvm bundle exec rspec spec/ai_agents/commerce/chat_agent_spec.rb -e "VoidOrder"
```

Expected: PASS

- [ ] **Step 2.6: Run rubocop on the file**

```sh
with-rvm bundle exec rubocop app/domains/commerce/ai_agents/commerce/chat_agent/tools.rb
```

Expected: no offenses.

- [ ] **Step 2.7: Stage**

```sh
git add app/domains/commerce/ai_agents/commerce/chat_agent/tools.rb spec/ai_agents/commerce/
```

---

## Task 3: Restore Queue tool toon data (Spec 1.2)

**Files:**
- Modify: `app/domains/calendar/ai_agents/calendar/chat_agent/tools/queue.rb`
- Test: `spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb`

**Pre-task verification:** confirm `updated_waiting_list` helper exists on the Base class:

```sh
grep -rn 'updated_waiting_list' app/domains/calendar/ai_agents/
```

Expected: at least one definition of `def updated_waiting_list` on the Base class. If absent, this fix needs the helper added — flag and pause for guidance.

- [ ] **Step 3.1: Locate or create the spec file**

```sh
ls spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb 2>/dev/null && echo "exists" || echo "create new"
```

- [ ] **Step 3.2: Write the failing test**

In `spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb`, add a test for the success-path response shape:

```ruby
require "rails_helper"

RSpec.describe Calendar::ChatAgent::Tools::Queue do
  let(:account) { create(:account) }
  let(:chat) { create(:assistant_chat, account: account) }
  let(:tool) { described_class.new(chat: chat) }
  let(:customer) { create(:customer_record, account: account) }

  describe "#execute success response" do
    it "returns data.toon containing the queued event's queue ID" do
      result = tool.execute(customer_code: customer.code)
      parsed = JSON.parse(result.is_a?(RubyLLM::Tool::Halt) ? result.content : result)
      expect(parsed["status"]).to eq("done")
      expect(parsed.dig("data", "type")).to eq("queue")
      expect(parsed.dig("data", "toon")).to be_present
      # The toon string includes the event's queue ID (Q...)
      expect(parsed.dig("data", "toon")).to match(/Q[A-Za-z0-9]+/)
    end
  end
end
```

If existing factories differ from these names, adapt to match.

- [ ] **Step 3.3: Run the test to verify it fails**

```sh
with-rvm bundle exec rspec spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb
```

Expected: FAIL — the response currently lacks the `data` key (it's commented out at line 55).

- [ ] **Step 3.4: Apply the fix**

Edit `app/domains/calendar/ai_agents/calendar/chat_agent/tools/queue.rb` lines 51–57:

Old:
```ruby
(
  {
    status: :done,
    message: "Success: #{customer.full_name} queued",
    # data: {type: "queue", toon: "#{event.to_string_toon_queue}\n---\n#{updated_waiting_list}"}
  }.to_json
)
```

New:
```ruby
(
  {
    status: :done,
    message: "Success: #{customer.full_name} queued",
    data: {type: "queue", toon: "#{event.to_string_toon_queue}\n---\n#{updated_waiting_list}"}
  }.to_json
)
```

- [ ] **Step 3.5: Run the test to verify it passes**

```sh
with-rvm bundle exec rspec spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb
```

Expected: PASS

- [ ] **Step 3.6: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/calendar/ai_agents/calendar/chat_agent/tools/queue.rb
```

- [ ] **Step 3.7: Stage**

```sh
git add app/domains/calendar/ai_agents/calendar/chat_agent/tools/queue.rb spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb
```

---

## Task 4: Restore StartSession tool toon data (Spec 1.3)

**Files:**
- Modify: `app/domains/calendar/ai_agents/calendar/chat_agent/tools/start_session.rb`
- Test: `spec/ai_agents/calendar/chat_agent/tools/start_session_spec.rb`

- [ ] **Step 4.1: Write the failing test**

In `spec/ai_agents/calendar/chat_agent/tools/start_session_spec.rb`, add (or extend an existing example) a test for the success response data:

```ruby
describe "#execute success response data" do
  it "returns data.toon containing the updated waiting list" do
    queued_event = create(:calendar_event, :queued, account: account)
    result = tool.execute(queue_id: queued_event.hashid, professional_service: "haircut")
    parsed = JSON.parse(result.is_a?(RubyLLM::Tool::Halt) ? result.content : result)
    expect(parsed["status"]).to eq("done")
    expect(parsed.dig("data", "toon")).to be_present
  end
end
```

Adapt factory names and traits to match what already exists in this spec.

- [ ] **Step 4.2: Run the test to verify it fails**

```sh
with-rvm bundle exec rspec spec/ai_agents/calendar/chat_agent/tools/start_session_spec.rb
```

Expected: FAIL — `data` key is currently absent.

- [ ] **Step 4.3: Apply the fix**

Edit `app/domains/calendar/ai_agents/calendar/chat_agent/tools/start_session.rb` lines 89–95:

Old:
```ruby
halt(
  {
    status: :done,
    message: "Session started with #{event.customer.full_name}",
    # data: {type: "queue", toon: "#{event.to_string_toon_queue}\n---\n#{updated_waiting_list}"}
  }.to_json
)
```

New:
```ruby
halt(
  {
    status: :done,
    message: "Session started with #{event.customer.full_name}",
    data: {type: "queue", toon: "#{event.to_string_toon_queue}\n---\n#{updated_waiting_list}"}
  }.to_json
)
```

- [ ] **Step 4.4: Run the test to verify it passes**

```sh
with-rvm bundle exec rspec spec/ai_agents/calendar/chat_agent/tools/start_session_spec.rb
```

Expected: PASS

- [ ] **Step 4.5: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/calendar/ai_agents/calendar/chat_agent/tools/start_session.rb
```

- [ ] **Step 4.6: Stage**

```sh
git add app/domains/calendar/ai_agents/calendar/chat_agent/tools/start_session.rb spec/ai_agents/calendar/chat_agent/tools/start_session_spec.rb
```

---

## Task 5: Restore FinishSession tool toon data (Spec 1.4)

**Files:**
- Modify: `app/domains/calendar/ai_agents/calendar/chat_agent/tools/finish_session.rb`
- Test: `spec/ai_agents/calendar/chat_agent/tools/finish_session_spec.rb`

- [ ] **Step 5.1: Write the failing test**

In `spec/ai_agents/calendar/chat_agent/tools/finish_session_spec.rb`:

```ruby
describe "#execute success response data" do
  it "returns data.toon containing both updated lists" do
    in_session = create(:calendar_event, :in_session, account: account)
    result = tool.execute(queue_id: in_session.hashid)
    parsed = JSON.parse(result.is_a?(RubyLLM::Tool::Halt) ? result.content : result)
    expect(parsed["status"]).to eq("done")
    expect(parsed.dig("data", "toon")).to be_present
  end
end
```

- [ ] **Step 5.2: Run the test to verify it fails**

```sh
with-rvm bundle exec rspec spec/ai_agents/calendar/chat_agent/tools/finish_session_spec.rb
```

Expected: FAIL — `data` key is currently absent.

- [ ] **Step 5.3: Apply the fix**

Edit `app/domains/calendar/ai_agents/calendar/chat_agent/tools/finish_session.rb` lines 60–69:

Old:
```ruby
halt(
  {
    status: :done,
    message: "Session finished: #{event.customer.full_name}",
    # data: {
    #   type: "queue",
    #   toon: "#{event.to_string_toon_queue}\n---\n#{updated_in_session_list}\n---\n#{updated_waiting_list}"
    # }
  }.to_json
)
```

New:
```ruby
halt(
  {
    status: :done,
    message: "Session finished: #{event.customer.full_name}",
    data: {
      type: "queue",
      toon: "#{event.to_string_toon_queue}\n---\n#{updated_in_session_list}\n---\n#{updated_waiting_list}"
    }
  }.to_json
)
```

**Pre-edit verification:** confirm `updated_in_session_list` helper exists alongside `updated_waiting_list`:

```sh
grep -rn 'updated_in_session_list\|updated_waiting_list' app/domains/calendar/ai_agents/
```

If `updated_in_session_list` is missing, flag and pause for guidance.

- [ ] **Step 5.4: Run the test to verify it passes**

```sh
with-rvm bundle exec rspec spec/ai_agents/calendar/chat_agent/tools/finish_session_spec.rb
```

Expected: PASS

- [ ] **Step 5.5: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/calendar/ai_agents/calendar/chat_agent/tools/finish_session.rb
```

- [ ] **Step 5.6: Stage**

```sh
git add app/domains/calendar/ai_agents/calendar/chat_agent/tools/finish_session.rb spec/ai_agents/calendar/chat_agent/tools/finish_session_spec.rb
```

---

## Task 6: Fix InSessionList undefined `profile_code` in rescue (Spec 1.5)

**Files:**
- Modify: `app/domains/calendar/ai_agents/calendar/chat_agent/tools/in_session_list.rb`
- Test: `spec/ai_agents/calendar/chat_agent/tools/in_session_list_spec.rb`

- [ ] **Step 6.1: Write the failing test**

```ruby
require "rails_helper"

RSpec.describe Calendar::ChatAgent::Tools::InSessionList do
  let(:account) { create(:account) }
  let(:chat) { create(:assistant_chat, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  describe "#execute with non-existent customer_code" do
    it "returns a Failure string and does not raise NameError" do
      expect { tool.execute(customer_code: "C-DOES-NOT-EXIST") }.not_to raise_error
      result = tool.execute(customer_code: "C-DOES-NOT-EXIST")
      expect(result).to start_with("Failure:")
      expect(result).to include("C-DOES-NOT-EXIST")
    end
  end
end
```

- [ ] **Step 6.2: Run the test to verify it fails**

```sh
with-rvm bundle exec rspec spec/ai_agents/calendar/chat_agent/tools/in_session_list_spec.rb
```

Expected: FAIL with `NameError: undefined local variable or method 'profile_code'`

- [ ] **Step 6.3: Apply the fix**

Edit `app/domains/calendar/ai_agents/calendar/chat_agent/tools/in_session_list.rb` line 21:

Old:
```ruby
rescue ActiveRecord::RecordNotFound
  "Failure: #{Customer.t(:code)} #{profile_code} does not exists"
```

New:
```ruby
rescue ActiveRecord::RecordNotFound
  "Failure: #{Customer.t(:code)} #{customer_code} does not exist"
```

(Both fixes — the variable rename AND the typo "exists" → "exist" — are made together; the spec asserts the message contains the code so either spelling passes for now, but the typo correction is small and on-topic.)

- [ ] **Step 6.4: Run the test to verify it passes**

```sh
with-rvm bundle exec rspec spec/ai_agents/calendar/chat_agent/tools/in_session_list_spec.rb
```

Expected: PASS

- [ ] **Step 6.5: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/calendar/ai_agents/calendar/chat_agent/tools/in_session_list.rb
```

- [ ] **Step 6.6: Stage**

```sh
git add app/domains/calendar/ai_agents/calendar/chat_agent/tools/in_session_list.rb spec/ai_agents/calendar/chat_agent/tools/in_session_list_spec.rb
```

---

## Task 7: Fix WaitingList rescue `customer_name` reference (Spec 1.6)

**Files:**
- Modify: `app/domains/calendar/ai_agents/calendar/chat_agent/tools/waiting_list.rb`
- Test: `spec/ai_agents/calendar/chat_agent/tools/waiting_list_spec.rb`

- [ ] **Step 7.1: Write the failing test**

```ruby
require "rails_helper"

RSpec.describe Calendar::ChatAgent::Tools::WaitingList do
  let(:account) { create(:account) }
  let(:chat) { create(:assistant_chat, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  describe "#execute with non-existent customer_code" do
    it "returns a Failure string referencing the customer_code value" do
      result = tool.execute(customer_code: "C-NOPE-1234")
      expect(result).to be_a(String).and start_with("Failure:")
      expect(result).to include("C-NOPE-1234")
    end
  end
end
```

- [ ] **Step 7.2: Run the test to verify it fails**

```sh
with-rvm bundle exec rspec spec/ai_agents/calendar/chat_agent/tools/waiting_list_spec.rb
```

Expected: FAIL — current rescue references `customer_name` which is nil when only `customer_code` is passed; the message will not contain `C-NOPE-1234`.

- [ ] **Step 7.3: Apply the fix**

Edit `app/domains/calendar/ai_agents/calendar/chat_agent/tools/waiting_list.rb` line 21:

Old:
```ruby
rescue ActiveRecord::RecordNotFound
  "Failure: #{Customer.t(:code)} #{customer_name} does not exists"
```

New:
```ruby
rescue ActiveRecord::RecordNotFound
  "Failure: #{Customer.t(:code)} #{customer_code} does not exist"
```

- [ ] **Step 7.4: Run the test to verify it passes**

```sh
with-rvm bundle exec rspec spec/ai_agents/calendar/chat_agent/tools/waiting_list_spec.rb
```

Expected: PASS

- [ ] **Step 7.5: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/calendar/ai_agents/calendar/chat_agent/tools/waiting_list.rb
```

- [ ] **Step 7.6: Stage**

```sh
git add app/domains/calendar/ai_agents/calendar/chat_agent/tools/waiting_list.rb spec/ai_agents/calendar/chat_agent/tools/waiting_list_spec.rb
```

---

## Task 8: Add `idle` to `handle_terminal_halt` terminal status set (Spec 1.7)

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/base_tool.rb`
- Test: `spec/ai_agents/assistant/base_tool_spec.rb`

- [ ] **Step 8.1: Locate or create the spec file**

```sh
ls spec/ai_agents/assistant/base_tool_spec.rb 2>/dev/null && echo "exists" || echo "create new"
```

- [ ] **Step 8.2: Write the failing test**

In `spec/ai_agents/assistant/base_tool_spec.rb` (create if absent):

```ruby
require "rails_helper"

RSpec.describe Assistant::BaseTool do
  let(:account) { create(:account) }
  let(:chat) { create(:assistant_chat, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  describe "#handle_terminal_halt" do
    let(:halt_response) do
      Class.new do
        attr_reader :content
        def initialize(content); @content = content; end
        def is_a?(klass); klass == RubyLLM::Tool::Halt; end
      end
    end

    it "halts when status is 'done'" do
      response = halt_response.new({status: "done", message: "ok"}.to_json)
      result = tool.handle_terminal_halt(response)
      expect(result).to be_a(RubyLLM::Tool::Halt)
    end

    it "halts when status is 'unfulfilled'" do
      response = halt_response.new({status: "unfulfilled", message: "fail"}.to_json)
      result = tool.handle_terminal_halt(response)
      expect(result).to be_a(RubyLLM::Tool::Halt)
    end

    it "halts when status is 'idle'" do
      response = halt_response.new({status: "idle", message: "out of scope"}.to_json)
      result = tool.handle_terminal_halt(response)
      expect(result).to be_a(RubyLLM::Tool::Halt)
    end

    it "does not halt when status is 'need feedback'" do
      response = halt_response.new({status: "need feedback", message: "more info?"}.to_json)
      result = tool.handle_terminal_halt(response)
      expect(result).not_to be_a(RubyLLM::Tool::Halt)
    end
  end
end
```

If a spec file already exists, append the `'idle'` and 'unfulfilled' examples to the existing `#handle_terminal_halt` describe block.

- [ ] **Step 8.3: Run the test to verify the `idle` case fails**

```sh
with-rvm bundle exec rspec spec/ai_agents/assistant/base_tool_spec.rb -e "idle"
```

Expected: FAIL — the `'idle'` case currently does not halt because the whitelist is `%w[done unfulfilled]` (after Task 1 rename).

- [ ] **Step 8.4: Apply the fix**

Edit `app/domains/assistant/ai_agents/assistant/base_tool.rb` line 85:

Old (post Task 1 rename):
```ruby
if %w[done unfulfilled].include?(parsed["status"])
```

New:
```ruby
if %w[done unfulfilled idle].include?(parsed["status"])
```

Also update the `SUBAGENT_PROMPT` heredoc on lines 9–21 if it lists terminal statuses; the comment "When your status is 'done' or 'unfullfilled'" (now 'unfulfilled' after Task 1) should mention idle as well:

Old (post Task 1):
```
CRITICAL: When your status is "done" or "unfulfilled", your response is final.
Do NOT make any further tool calls after setting either of these statuses.
```

New:
```
CRITICAL: When your status is "done", "unfulfilled", or "idle", your response is final.
Do NOT make any further tool calls after setting any of these statuses.
```

- [ ] **Step 8.5: Run the test to verify it passes**

```sh
with-rvm bundle exec rspec spec/ai_agents/assistant/base_tool_spec.rb
```

Expected: ALL PASS (including the `'need feedback'` no-halt case as a regression guard)

- [ ] **Step 8.6: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/assistant/ai_agents/assistant/base_tool.rb
```

- [ ] **Step 8.7: Stage**

```sh
git add app/domains/assistant/ai_agents/assistant/base_tool.rb spec/ai_agents/assistant/base_tool_spec.rb
```

---

## Task 9: Customer Create/Update return `:unfulfilled` on validation failure (Spec 1.8)

**Files:**
- Modify: `app/domains/customer/ai_agents/customer/chat_agent/tools/create.rb`
- Modify: `app/domains/customer/ai_agents/customer/chat_agent/tools/update.rb`
- Test: `spec/ai_agents/customer/chat_agent/tools/create_spec.rb`
- Test: `spec/ai_agents/customer/chat_agent/tools/update_spec.rb`

- [ ] **Step 9.1: Locate existing specs**

```sh
ls spec/ai_agents/customer/chat_agent/tools/{create,update}_spec.rb 2>/dev/null
```

- [ ] **Step 9.2: Write the failing test for Create**

In `spec/ai_agents/customer/chat_agent/tools/create_spec.rb`:

```ruby
describe "#execute on validation failure" do
  it "returns status 'unfulfilled' (not 'done')" do
    # Force a validation failure by passing an invalid email format
    result = tool.execute(name: "John", email: "not-an-email")
    parsed = JSON.parse(result.is_a?(RubyLLM::Tool::Halt) ? result.content : result)
    expect(parsed["status"]).to eq("unfulfilled")
    expect(parsed["message"]).to start_with("Failure:")
  end
end
```

Adapt the validation trigger (which field actually fails validation) to whatever the Customer model rejects.

- [ ] **Step 9.3: Write the failing test for Update**

In `spec/ai_agents/customer/chat_agent/tools/update_spec.rb`:

```ruby
describe "#execute on validation failure" do
  it "returns status 'unfulfilled' (not 'done')" do
    customer = create(:customer_record, account: account)
    result = tool.execute(code: customer.code, email: "not-an-email")
    parsed = JSON.parse(result.is_a?(RubyLLM::Tool::Halt) ? result.content : result)
    expect(parsed["status"]).to eq("unfulfilled")
    expect(parsed["message"]).to start_with("Failure:")
  end
end
```

- [ ] **Step 9.4: Run both tests to verify they fail**

```sh
with-rvm bundle exec rspec spec/ai_agents/customer/chat_agent/tools/create_spec.rb spec/ai_agents/customer/chat_agent/tools/update_spec.rb -e "unfulfilled"
```

Expected: FAIL — current tools halt with `status: :done` on validation failure.

- [ ] **Step 9.5: Apply the Create fix**

Edit `app/domains/customer/ai_agents/customer/chat_agent/tools/create.rb` line 37:

Old:
```ruby
halt({status: :done, message: "Failure: Invalid #{customer.errors.full_messages.to_sentence}"}.to_json)
```

New:
```ruby
halt({status: :unfulfilled, message: "Failure: Invalid #{customer.errors.full_messages.to_sentence}"}.to_json)
```

Also update the rescue at line 40 (the `rescue => e` handler returning generic errors should also use `:unfulfilled`):

Old:
```ruby
rescue => e
  halt({status: :done, message: "Error: #{e.message}"}.to_json)
end
```

New:
```ruby
rescue => e
  halt({status: :unfulfilled, message: "Error: #{e.message}"}.to_json)
end
```

- [ ] **Step 9.6: Apply the Update fix**

Edit `app/domains/customer/ai_agents/customer/chat_agent/tools/update.rb` lines 33, 36, 38:

Old:
```ruby
halt({status: :done, message: "Failure: #{customer.errors.full_messages.to_sentence}"}.to_json)
end
rescue ActiveRecord::RecordNotFound
  halt({status: :done, message: "Failure: Customer's #{Customer.t(:code)} #{code} does not exists"}.to_json)
rescue => e
  halt({status: :done, message: "Error: #{e.message}"}.to_json)
```

New:
```ruby
halt({status: :unfulfilled, message: "Failure: #{customer.errors.full_messages.to_sentence}"}.to_json)
end
rescue ActiveRecord::RecordNotFound
  halt({status: :unfulfilled, message: "Failure: Customer's #{Customer.t(:code)} #{code} does not exist"}.to_json)
rescue => e
  halt({status: :unfulfilled, message: "Error: #{e.message}"}.to_json)
```

(Also fixed "exists" typo on the RecordNotFound message.)

- [ ] **Step 9.7: Run both tests to verify they pass**

```sh
with-rvm bundle exec rspec spec/ai_agents/customer/chat_agent/tools/create_spec.rb spec/ai_agents/customer/chat_agent/tools/update_spec.rb
```

Expected: ALL PASS

- [ ] **Step 9.8: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/customer/ai_agents/customer/chat_agent/tools/create.rb app/domains/customer/ai_agents/customer/chat_agent/tools/update.rb
```

- [ ] **Step 9.9: Stage**

```sh
git add app/domains/customer/ai_agents/customer/chat_agent/tools/create.rb app/domains/customer/ai_agents/customer/chat_agent/tools/update.rb spec/ai_agents/customer/chat_agent/tools/
```

---

## Task 10: PlanExecutor structural fix — branch on response status (Spec 1.10)

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/plan_executor.rb`
- Test: `spec/ai_agents/assistant/plan_executor_spec.rb`

**Pre-task verification:** Confirm the Plan model API used below. The current `PlanExecutor` calls `@plan.mark_step!`, `@plan.paused!`, `@plan.failed!`, `@plan.completed!`, `@plan.next_runnable_steps`, `@plan.all_completed?`, `@plan.steps`. The plan model is at `app/domains/assistant/models/assistant/plan.rb` (or similar — verify with `find app/ -name 'plan.rb' | grep assistant`).

```sh
find app/ -name 'plan.rb' | grep -i assistant
```

Read the file to confirm the actual state machine method names. If they differ, adapt the code below.

- [ ] **Step 10.1: Locate or create the spec file**

```sh
ls spec/ai_agents/assistant/plan_executor_spec.rb 2>/dev/null && echo "exists" || echo "create new"
```

- [ ] **Step 10.2: Write the failing tests (three branches)**

In `spec/ai_agents/assistant/plan_executor_spec.rb`:

```ruby
require "rails_helper"

RSpec.describe Assistant::PlanExecutor do
  let(:account) { create(:account) }
  let(:chat) { create(:assistant_chat, account: account) }

  describe "#execute_step status branching" do
    let(:plan) do
      create(:assistant_plan, chat: chat, account: account, steps: [
        {"id" => "s1", "domain" => "customer", "intent" => "find Maria", "query" => "find Maria", "status" => "pending"},
        {"id" => "s2", "domain" => "calendar", "intent" => "queue Maria", "query" => "queue ...", "status" => "pending"}
      ])
    end

    it "marks step :completed and advances when sub-agent returns status 'done'" do
      allow_any_instance_of(Customer::SubAgentTool).to receive(:execute).and_return(
        {status: "done", message: "Found Maria C-ABC"}.to_json
      )
      allow_any_instance_of(Calendar::SubAgentTool).to receive(:execute).and_return(
        {status: "done", message: "queued"}.to_json
      )
      described_class.new(plan).run
      expect(plan.reload.steps.find { |s| s["id"] == "s1" }["status"]).to eq("completed")
      expect(plan.steps.find { |s| s["id"] == "s2" }["status"]).to eq("completed")
    end

    it "marks step :failed and pauses plan when sub-agent returns status 'unfulfilled'" do
      allow_any_instance_of(Customer::SubAgentTool).to receive(:execute).and_return(
        {status: "unfulfilled", message: "no match"}.to_json
      )
      described_class.new(plan).run
      expect(plan.reload.steps.find { |s| s["id"] == "s1" }["status"]).to eq("failed")
      # s2 must NOT have advanced
      expect(plan.steps.find { |s| s["id"] == "s2" }["status"]).to eq("pending")
      expect(plan.paused?).to be true
    end

    it "marks step :paused and pauses plan when sub-agent returns status 'need feedback'" do
      allow_any_instance_of(Customer::SubAgentTool).to receive(:execute).and_return(
        {status: "need feedback", message: "which Maria?"}.to_json
      )
      described_class.new(plan).run
      expect(plan.reload.steps.find { |s| s["id"] == "s1" }["status"]).to eq("paused")
      expect(plan.steps.find { |s| s["id"] == "s2" }["status"]).to eq("pending")
      expect(plan.paused?).to be true
    end
  end
end
```

If `:assistant_plan` factory does not exist or has different parameter shape, adapt to the existing factory definitions.

- [ ] **Step 10.3: Run the tests to verify they fail**

```sh
with-rvm bundle exec rspec spec/ai_agents/assistant/plan_executor_spec.rb
```

Expected: All three new examples FAIL — the current code marks every step `:completed` regardless of status.

- [ ] **Step 10.4: Apply the fix**

Edit `app/domains/assistant/ai_agents/assistant/plan_executor.rb` `execute_step` method (lines 54–75):

Old:
```ruby
def execute_step(step)
  @plan.mark_step!(step["id"], status: :running)

  tool_class = DOMAIN_TOOL_MAP.fetch(step["domain"])
  tool       = tool_class.new(chat: @chat)
  response   = tool.execute(query: step["query"], query_state: "initialise")

  raw     = response.is_a?(RubyLLM::Tool::Halt) ? response.content : response.to_s
  content = raw.is_a?(String) ? raw : raw.to_json
  parsed  = begin
    JSON.parse(content)
  rescue JSON::ParserError
    {}
  end
  message = parsed["message"].presence || content

  @plan.mark_step!(step["id"], status: :completed, result: content)
  broadcast_progress(step, :completed, message)
rescue => e
  @plan.mark_step!(step["id"], status: :failed, error: e.message)
  pause_and_notify(step, e.message)
end
```

New:
```ruby
def execute_step(step)
  @plan.mark_step!(step["id"], status: :running)

  tool_class = DOMAIN_TOOL_MAP.fetch(step["domain"])
  tool       = tool_class.new(chat: @chat)
  response   = tool.execute(query: step["query"], query_state: "initialise")

  raw     = response.is_a?(RubyLLM::Tool::Halt) ? response.content : response.to_s
  content = raw.is_a?(String) ? raw : raw.to_json
  parsed  = begin
    JSON.parse(content)
  rescue JSON::ParserError
    {}
  end
  message = parsed["message"].presence || content

  case parsed["status"]
  when "done"
    @plan.mark_step!(step["id"], status: :completed, result: content)
    broadcast_progress(step, :completed, message)
  when "unfulfilled"
    @plan.mark_step!(step["id"], status: :failed, result: content)
    pause_and_notify(step, message)
  else
    # need feedback, waiting confirmation, idle, or any other non-terminal
    @plan.mark_step!(step["id"], status: :paused, result: content)
    pause_and_notify(step, message)
  end
rescue => e
  @plan.mark_step!(step["id"], status: :failed, error: e.message)
  pause_and_notify(step, e.message)
end
```

**Verify Plan model accepts `:paused` status on `mark_step!`:**

```sh
grep -n 'def mark_step!' app/domains/assistant/models/
```

Read the implementation. If `mark_step!` only accepts a fixed enum (e.g., `[:running, :completed, :failed]`), the `:paused` step status is invalid. In that case, either:
- Add `:paused` to the enum, or
- Use `:failed` for both `unfulfilled` and `need feedback` branches (lossier but compatible).

Adapt the fix above based on what the Plan model actually supports. Note any change in the spec assertions.

- [ ] **Step 10.5: Run the tests to verify they pass**

```sh
with-rvm bundle exec rspec spec/ai_agents/assistant/plan_executor_spec.rb
```

Expected: ALL PASS

- [ ] **Step 10.6: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/assistant/ai_agents/assistant/plan_executor.rb
```

- [ ] **Step 10.7: Stage**

```sh
git add app/domains/assistant/ai_agents/assistant/plan_executor.rb spec/ai_agents/assistant/plan_executor_spec.rb
```

---

## Task 11: Move `RESULT_LIMIT` constant to its actual consumer (Spec 1.11)

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/base_tool.rb` (remove `RESULT_LIMIT = 20`)
- Modify: `app/domains/provider/ai_agents/provider/chat_agent/tools/find.rb` (add `PROVIDER_FIND_LIMIT = 20` and use it)
- Test: `spec/ai_agents/provider/chat_agent/tools/find_spec.rb` (existing — should continue to pass)

- [ ] **Step 11.1: Verify no other consumers of `RESULT_LIMIT`**

```sh
grep -rn 'RESULT_LIMIT' app/ spec/
```

Expected output: only one or two hits — the definition in `base_tool.rb:5` and the use in `find.rb:43`. If any other files reference `RESULT_LIMIT`, flag and pause.

- [ ] **Step 11.2: Run the existing Find spec to baseline-pass**

```sh
with-rvm bundle exec rspec spec/ai_agents/provider/chat_agent/tools/find_spec.rb
```

Expected: PASS (baseline). If it doesn't pass currently, fix any unrelated failures before continuing.

- [ ] **Step 11.3: Apply the constant move**

Edit `app/domains/assistant/ai_agents/assistant/base_tool.rb` — delete line 5 (`RESULT_LIMIT = 20`):

Old (lines 4–6):
```ruby
  class BaseTool < RubyLLM::Tool
    RESULT_LIMIT = 20

    with_params cache_control: { type: 'ephemeral' }
```

New:
```ruby
  class BaseTool < RubyLLM::Tool
    with_params cache_control: { type: 'ephemeral' }
```

Edit `app/domains/provider/ai_agents/provider/chat_agent/tools/find.rb`:

Add a constant near the class top (after the `description` declaration). Around line 5–8:

Old (line 6):
```ruby
class Find < Assistant::BaseTool
  description "Finds existing #{Provider.t(:term)} information"

  params do
```

New:
```ruby
class Find < Assistant::BaseTool
  description "Finds existing #{Provider.t(:term)} information"

  PROVIDER_FIND_LIMIT = 20

  params do
```

Update line 42:

Old:
```ruby
profiles_output(profiles.limit(RESULT_LIMIT), query)
```

New:
```ruby
profiles_output(profiles.limit(PROVIDER_FIND_LIMIT), query)
```

- [ ] **Step 11.4: Run the existing Find spec to verify it still passes**

```sh
with-rvm bundle exec rspec spec/ai_agents/provider/chat_agent/tools/find_spec.rb
```

Expected: PASS.

- [ ] **Step 11.5: Verify no remaining `RESULT_LIMIT` references**

```sh
grep -rn 'RESULT_LIMIT' app/ spec/
```

Expected: zero hits (only `PROVIDER_FIND_LIMIT` references).

- [ ] **Step 11.6: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/assistant/ai_agents/assistant/base_tool.rb app/domains/provider/ai_agents/provider/chat_agent/tools/find.rb
```

- [ ] **Step 11.7: Stage**

```sh
git add app/domains/assistant/ai_agents/assistant/base_tool.rb app/domains/provider/ai_agents/provider/chat_agent/tools/find.rb
```

---

## Task 12: Fix IntentRouter walk-in regex (Spec 1.12)

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/intent_router.rb`
- Test: `spec/ai_agents/assistant/intent_router_spec.rb`

- [ ] **Step 12.1: Locate or create the spec file**

```sh
ls spec/ai_agents/assistant/intent_router_spec.rb 2>/dev/null && echo "exists" || echo "create new"
```

- [ ] **Step 12.2: Write the failing test**

In `spec/ai_agents/assistant/intent_router_spec.rb` (extend or create):

```ruby
require "rails_helper"

RSpec.describe Assistant::IntentRouter do
  let(:account) { create(:account) }
  let(:chatai) { create(:assistant_chat, account: account) }

  describe "#calendar_walk_in?" do
    def walk_in_test(message)
      router = described_class.new(chatai, message)
      router.send(:calendar_walk_in?, :calendar)
    end

    it "returns true for 'start session for Maria' (no codes)" do
      expect(walk_in_test("start a session for Maria")).to be true
    end

    it "returns false when message contains a Queue code (#Q...)" do
      expect(walk_in_test("start session #Q3MX7")).to be false
    end

    it "returns true when message contains a non-Queue hash code (#R..., #T..., #Z...)" do
      expect(walk_in_test("start session #R1234")).to be true
      expect(walk_in_test("start session #T1234")).to be true
      expect(walk_in_test("start session #Z1234")).to be true
    end

    it "returns true when message contains a Provider code (#P...) but is also a walk-in start session" do
      # Provider code presence does NOT prevent walk-in detection per chat_ai.rb walk-in spec.
      expect(walk_in_test("start session for Maria with #P1234")).to be true
    end

    it "returns true when message contains a Customer code (#C...) — walk-in still applies if no Queue ID" do
      # Customer code presence does NOT prevent walk-in detection per chat_ai.rb walk-in spec.
      expect(walk_in_test("start session for #C1234")).to be true
    end

    it "returns false when domain is not :calendar" do
      expect(walk_in_test("start a session for Maria")).to be true # baseline
      router = described_class.new(chatai, "start a session for Maria")
      expect(router.send(:calendar_walk_in?, :commerce)).to be false
    end
  end
end
```

Note: the original regex was `/#(?![PC])[A-Za-z0-9]{4,}/i` — meaning "any hash code NOT starting with P or C". This wrongly returns true for `#R...`, `#T...`, etc. The fix narrows the match to only `#Q...`. This means walk-in is only suppressed when an explicit Queue code is present, which is the original intent.

The "Provider code" and "Customer code" examples now reflect the corrected behavior: per the orchestrator's walk-in spec (chat_ai.rb line 177), only a Queue ID prevents walk-in.

- [ ] **Step 12.3: Run the tests to verify they fail**

```sh
with-rvm bundle exec rspec spec/ai_agents/assistant/intent_router_spec.rb -e "walk_in"
```

Expected: FAIL on the `#R...`/`#T...`/`#Z...` cases (currently false, should be true) and on the `#P...`/`#C...` cases (currently false, should be true with corrected regex).

- [ ] **Step 12.4: Apply the fix**

Edit `app/domains/assistant/ai_agents/assistant/intent_router.rb` line 54:

Old:
```ruby
def calendar_walk_in?(domain)
  domain == :calendar &&
    @message.match?(/\bstart\b.+\bsession\b/i) &&
    !@message.match?(/#(?![PC])[A-Za-z0-9]{4,}/i)
end
```

New:
```ruby
def calendar_walk_in?(domain)
  domain == :calendar &&
    @message.match?(/\bstart\b.+\bsession\b/i) &&
    !@message.match?(/#Q[A-Za-z0-9]{4,}/i)
end
```

- [ ] **Step 12.5: Run the tests to verify they pass**

```sh
with-rvm bundle exec rspec spec/ai_agents/assistant/intent_router_spec.rb
```

Expected: ALL PASS.

- [ ] **Step 12.6: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/assistant/ai_agents/assistant/intent_router.rb
```

- [ ] **Step 12.7: Stage**

```sh
git add app/domains/assistant/ai_agents/assistant/intent_router.rb spec/ai_agents/assistant/intent_router_spec.rb
```

---

## Task 13: Layer 1 final check — full Ruby spec suite

- [ ] **Step 13.1: Run the full AI agent test suite**

```sh
with-rvm bundle exec rspec spec/ai_agents/
```

Expected: ALL PASS (excluding any tests tagged `:llm_chat` / `:mistral` / `:deepseek` which require VCR cassette playback that may break until Task 23).

If any non-VCR spec fails, fix the cause before proceeding to Layer 2.

- [ ] **Step 13.2: Run rubocop on all Layer 1 modified files**

```sh
with-rvm bundle exec rubocop app/domains/
```

Expected: clean.

---

## Task 14: Orchestrator prompt fixes — `assistant/chat_ai.rb` (Spec 2.A.1–13)

**File:** `app/domains/assistant/ai_agents/assistant/chat_ai.rb`

This task batches all 13 orchestrator prompt changes into one edit pass on the same file. No new specs (prompt-only changes are verified via VCR re-record in Task 23). RuboCop verification at the end.

- [ ] **Step 14.1: Apply 2.A.1 — Rule 5 includes `unfulfilled`**

Edit line 82 (post Task 1 rename):

Old:
```
5. If no sub-agent conversation is in progress (status from previous turn was "done", "idle", or no previous tool call),
   classify the current user request and call the correct sub-agent tool.
```

New:
```
5. If no sub-agent conversation is in progress (status from previous turn was "done", "idle", "unfulfilled", or no previous tool call),
   classify the current user request and call the correct sub-agent tool.
```

- [ ] **Step 14.2: Apply 2.A.2 — Escape clause in rule 2**

Edit lines 72–74. Append an escape clause after rule 2's instructions:

Old:
```
2. Look at your last tool call result from a previous turn. If its status was "need feedback" or "waiting confirmation",
   forward the user's current message to that SAME sub-agent tool. Pass the user's exact message.
   Do NOT re-classify. Do NOT interpret or rephrase.
```

New:
```
2. Look at your last tool call result from a previous turn. If its status was "need feedback" or "waiting confirmation",
   forward the user's current message to that SAME sub-agent tool. Pass the user's exact message.
   Do NOT re-classify. Do NOT interpret or rephrase.
   ESCAPE CLAUSE: If the user's message clearly signals a different intent (e.g., "cancel", "never mind", "instead", "actually"),
   disregard the pending feedback state and re-classify per rule 5.
```

- [ ] **Step 14.3: Apply 2.A.3 — TOON block absence fallback**

Edit the CUSTOMER CODE RESOLUTION section (around line 106–112) — add a fallback bullet at the end of that section:

After the existing "EXCEPTION" bullet at line 112, insert:

```
- TOON ABSENCE FALLBACK: If the corresponding `customer_waiting_list` or `customer_in_session_list` TOON block
  is absent from your instructions (the system suppresses these blocks when the underlying lists exceed 20 entries),
  do NOT assume the list is empty. Call the appropriate domain sub-agent to retrieve the data.
```

Apply the same fallback to the PROVIDER NAME RESOLUTION section (after line 104):

```
- TOON ABSENCE FALLBACK: If the `available_providers_today` TOON block is absent from your instructions,
  do NOT assume there are no available providers. Call the Provider sub-agent to resolve the name.
```

And to QUEUE ID RESOLUTION (after line 119):

```
- TOON ABSENCE FALLBACK: If the relevant TOON block is absent, route the name to the Calendar sub-agent
  rather than treating the list as empty.
```

- [ ] **Step 14.4: Apply 2.A.4 — Walk-in ordinal cascade**

Edit lines 170–174 — replace the AND-gated trigger with a cascading evaluation. Re-locate the actual lines via `grep -n 'Trigger walk-in ONLY' app/domains/assistant/ai_agents/assistant/chat_ai.rb`.

Old:
```
Trigger walk-in ONLY when ALL of the following are true:
- The `available_providers_today` list has at least one entry, AND
- The `customer_waiting_list` is empty, AND
- The message contains "start session", "begin session", "start a session", "walk in", or "walk-in" (case-insensitive), AND
- The message does NOT contain "enqueue", "queue", "add to queue", "add to waiting list", or "put in queue".
```

New:
```
Trigger walk-in evaluation in cascading order. Each check is independent — the first match decides.
1. If the message contains "enqueue", "queue", "add to queue", "add to waiting list", or "put in queue":
   NOT a walk-in (Queue-only workflow applies).
2. Else if the message does not contain "start session", "begin session", "start a session", "walk in", or "walk-in":
   NOT a walk-in (no walk-in trigger phrase).
3. Else if the `customer_waiting_list` has at least one entry AND the user named someone in that list:
   NOT a walk-in (regular start-session workflow applies — the customer is already queued).
4. Else if the `available_providers_today` list has zero entries:
   NOT a walk-in (no provider available; route to Calendar sub-agent for explanation).
5. Else: this IS a walk-in. Proceed with the walk-in start session workflow below.
```

- [ ] **Step 14.5: Apply 2.A.5 — Step 3 queue-only guard**

Edit Step 3 in the queue-only workflow (around line 148–149):

Old:
```
Step 3 — Subsequent user replies:
Forward to the #{Customer.t(:term)} sub-agent (routing rule 2).
When the sub-agent finally returns "done" with a #{Customer.t(:code)}, immediately call the Calendar sub-agent using the determined Calendar call template.
```

New:
```
Step 3 — Subsequent user replies:
GUARD: If the previous step is FINISHED (the Calendar sub-agent already returned "done" for this workflow), do NOT re-enter the workflow. Return the existing result and STOP.
Otherwise: Forward to the #{Customer.t(:term)} sub-agent (routing rule 2).
When the sub-agent finally returns "done" with a #{Customer.t(:code)}, immediately call the Calendar sub-agent using the determined Calendar call template.
```

- [ ] **Step 14.6: Apply 2.A.6 — Planner/RetryPlan are not domain sub-agents**

Edit just before "Routing rules (follow in strict order):" (around line 70). Add a clarification block:

```
NOTE — Planner and RetryPlan are NOT domain sub-agents:
PlannerTool and RetryPlanTool are orchestration helpers. Routing rules 1–5 below apply only to
domain sub-agents (Customer, Provider, Calendar, Commerce, Conversational). When you call PlannerTool
(per RULE 0) or RetryPlanTool (per RULE 0b), follow those rules' guidance — do not apply 1–5 to them.
```

- [ ] **Step 14.7: Apply 2.A.7 — Unified terminology**

This is a stylistic find-and-replace pass. Replace mixed terminology with the single term "domain sub-agent call" in the routing rules section. Specifically:

- "sub-agent tool" / "sub-agent" / "tool" → "domain sub-agent call" (when the sense is "make a call to a domain sub-agent"). Keep "sub-agent" alone when referring to the sub-agent itself, not the call.

This is judgment-call edits. Read through lines 41–86 and standardize. Don't touch CAPABILITIES descriptions or sub-agent name references. Examples:

Old: `call the correct sub-agent tool`
New: `make the correct domain sub-agent call`

Old: `STOP — return the result to the user immediately. Do not make another sub-agent call.`
New: `STOP — return the result to the user immediately. Do not make another domain sub-agent call.`

- [ ] **Step 14.8: Apply 2.A.8 — `query_state` tied to specific routing rules**

Edit lines 87–92. Move the `query_state` explanation into the bodies of rules 2 and 5 (where it actually applies), and remove the standalone block.

Currently (lines 87–92):
```
How to call sub-agents:
- All information (codes, names, details) must go inside the query text as a natural language instruction.
- Example: query="finish session Q9iE5" or query="start session Q9iE5 with P5MX8, service: haircut"
- Do NOT pass codes as separate parameters — only use the query and query_state fields.
- query_state values: use "initialise" to start a new sub-agent session (clears prior context).
  Use "reply" for all subsequent turns forwarding messages to the same sub-agent.
```

Update to (drop the query_state lines from this block; add them as inline notes in rules 2 and 5):

```
How to call sub-agents:
- All information (codes, names, details) must go inside the query text as a natural language instruction.
- Example: query="finish session Q9iE5" or query="start session Q9iE5 with P5MX8, service: haircut"
- Do NOT pass codes as separate parameters — only use the query and query_state fields.
```

Then in rule 2, append:
```
   When forwarding, set query_state="reply".
```

In rule 5, append:
```
   Use query_state="initialise" since this starts a new sub-agent session.
```

- [ ] **Step 14.9: Apply 2.A.9 — Walk-in customer/provider name disambiguation**

Edit the start-session workflow (around line 152–166). Add explicit disambiguation guidance:

After line 153 "When the user says 'start session [name]'…":

```
NAME DISAMBIGUATION — when the user provides multiple names in one request:
- Names following "for", "queue", "register" refer to the #{Customer.t(:term)}.
- Names following "with", "by", "see Dr.", "see Nurse" refer to the #{Provider.t(:term)}.
Example: "start a session for Maria with Dr. Reyes" → Maria is the customer, Dr. Reyes is the provider.
```

- [ ] **Step 14.10: Apply 2.A.10 — Multi-name walk-in interleaving**

In the walk-in workflow (around line 191–200), add:

```
MULTI-NAME WALK-IN — when both customer and provider names are present and neither is in the
respective transient roster (so both need sub-agent resolution):
1. Resolve the #{Customer.t(:term)} code first via the #{Customer.t(:term)} sub-agent.
2. After step 1 returns "done" with a code, resolve the #{Provider.t(:term)} code via the #{Provider.t(:term)} sub-agent.
3. After step 2 returns "done" with a code, call the Calendar sub-agent with both codes.
Do NOT call Calendar before both codes are obtained.
```

- [ ] **Step 14.11: Apply 2.A.11 — Billing fallback handled by orchestrator**

Edit line 55:

Old:
```
Note: there is no sub-agent for billing or payments. If the user asks about billing or payment methods (not checkout), use the Conversational sub-agent to explain that the feature is not yet available. Checkout operations on active orders are handled by the Commerce sub-agent.
```

New:
```
Note: there is no sub-agent for billing or payments. If the user asks about billing or payment methods (not checkout), respond directly with: "Billing and payment management is not yet available in this assistant." Do NOT call any sub-agent. Checkout operations on active orders are handled by the Commerce sub-agent.
This is the ONLY case where you may respond directly without calling a domain sub-agent (besides RULE 6 clarification requests).
```

- [ ] **Step 14.12: Apply 2.A.12 — Conversational 30-min retention note**

Edit line 42 (the Conversational sub-agent description):

Old:
```
- Conversational sub-agent: greetings (hello, hi, thanks, how are you), casual conversation, general questions about capabilities, and today's activity reports.
  Use this sub-agent when the user asks for a "summary", "report", "status", "overview", "dashboard", or "who is available today" — even if the phrasing includes the word "customers", "providers", or "orders".
  Do NOT use for queue operations (waiting list, queuing, starting/finishing sessions) — those belong to the Calendar sub-agent.
```

New:
```
- Conversational sub-agent: greetings (hello, hi, thanks, how are you), casual conversation, general questions about capabilities, and today's activity reports.
  Use this sub-agent when the user asks for a "summary", "report", "status", "overview", "dashboard", or "who is available today" — even if the phrasing includes the word "customers", "providers", or "orders".
  Do NOT use for queue operations (waiting list, queuing, starting/finishing sessions) — those belong to the Calendar sub-agent.
  Note: the Conversational sub-agent retains conversational context for 30 minutes of idle time before reset. Treat retained context as expected behavior.
```

- [ ] **Step 14.13: Apply 2.A.13 — Remove redundant COMMERCE RULE block**

Edit line 68 — delete the entire COMMERCE RULE bullet:

Old:
```
- COMMERCE RULE: When you call the Commerce sub-agent for any operation (add, remove, or finalize), that call is the ONLY sub-agent call you make in that turn. Whatever the Commerce sub-agent returns — success, failure, or any status — STOP immediately and return its response to the user. Do not call Commerce again. Do not call any other sub-agent. Do not infer that a finalize step is needed because an add or remove succeeded. Finalization requires an explicit user request in a separate message.
```

Delete this entire bullet. The behavior it describes is already covered by RULE 1 ("call a sub-agent tool ONCE per user message, then STOP and return the result") plus the existing constraint at line 64 ("Commerce operations are never part of a multi-step workflow — they are always single-step.").

- [ ] **Step 14.14: Run rubocop on the file**

```sh
with-rvm bundle exec rubocop app/domains/assistant/ai_agents/assistant/chat_ai.rb
```

Expected: clean.

- [ ] **Step 14.15: Smoke test — Ruby loads the file without error**

```sh
with-rvm bundle exec rails runner 'Rails.logger.info Assistant::ChatAI.instructions.length'
```

Expected: prints a number (instruction string length). If the heredoc has a syntax error, this will raise.

- [ ] **Step 14.16: Stage**

```sh
git add app/domains/assistant/ai_agents/assistant/chat_ai.rb
```

---

## Task 15: Customer agent prompt fixes — `customer/chat_agent.rb` (Spec 2.B.1–3)

**File:** `app/domains/customer/ai_agents/customer/chat_agent.rb`

- [ ] **Step 15.1: Apply 2.B.1 — Confirmation bypass requires exact phrase**

Edit line 47:

Old:
```
3. Confirm with the user before creating. Use exactly this wording: "#{Customer.t(:term)} name: [name]. Proceed with creation?" — nothing else.
   Exception: if the instruction includes any phrase indicating this is a walk-in or automated creation (e.g., "do not ask for confirmation", "this is a walk-in", "immediately"), skip this step and create immediately.
```

New:
```
3. Confirm with the user before creating. Use exactly this wording: "#{Customer.t(:term)} name: [name]. Proceed with creation?" — nothing else.
   Exception: skip this confirmation step ONLY when the instruction contains the exact bracketed phrase `[walk-in]` or `[automated]` (with literal square brackets). Otherwise always confirm before creating.
```

- [ ] **Step 15.2: Apply 2.B.2 — TOON-vs-message date rule**

Edit line 60:

Old:
```
- Always display ISO 8601 dates in human readable format e.g. "January 1, 1990" for dates and "January 1, 1990 at 2:30 PM" for datetimes
```

New:
```
- Date formatting:
  - Dates inside TOON data blocks must be preserved verbatim — do not reformat them. The TOON-preserved ISO format is for downstream parsing.
  - Dates in conversational prose (responses to the user) should use human-readable form, e.g., "January 1, 1990" for dates and "January 1, 1990 at 2:30 PM" for datetimes.
```

- [ ] **Step 15.3: Apply 2.B.3 — CAPABILITIES update entry requires customer code**

Edit lines 7–11 — update the CAPABILITIES constant:

Old:
```ruby
CAPABILITIES = [
  "search/retrieve by name, code, phone, email, address, or birthday",
  "create a new record",
  "update an existing record"
].freeze
```

New:
```ruby
CAPABILITIES = [
  "search/retrieve by name, code, phone, email, address, or birthday",
  "create a new record",
  "update an existing record (requires the customer code, e.g., C-XYZ, in the request)"
].freeze
```

- [ ] **Step 15.4: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/customer/ai_agents/customer/chat_agent.rb
```

- [ ] **Step 15.5: Smoke test**

```sh
with-rvm bundle exec rails runner 'Rails.logger.info Customer::ChatAgent.instructions.length'
```

- [ ] **Step 15.6: Stage**

```sh
git add app/domains/customer/ai_agents/customer/chat_agent.rb
```

---

## Task 16: Provider agent prompt fixes — `provider/chat_agent.rb` (Spec 2.C.1–3)

**File:** `app/domains/provider/ai_agents/provider/chat_agent.rb`

Read the file first to identify the exact line numbers for each edit:

```sh
cat app/domains/provider/ai_agents/provider/chat_agent.rb
```

- [ ] **Step 16.1: Apply 2.C.1 — Unsupported create/update fallback**

Find the section in the prompt where "Search-only — creating or updating … NOT supported" is mentioned. Replace it with:

Old:
```
Search-only — creating or updating a #{Provider.t(:term)} record is NOT supported.
```

New:
```
Search-only — creating or updating a #{Provider.t(:term)} record is NOT supported.
When the user requests a create or update operation, return a short message: "Provider record creation/update is not supported in this assistant. Please contact an administrator." Do NOT call any tool. Set status "unfulfilled".
```

- [ ] **Step 16.2: Apply 2.C.2 — TOON-vs-message date rule**

Find the existing date-formatting line in the Provider prompt (likely "Always display ISO 8601 dates…" similar to Customer). Replace with the same TOON-preservation pattern from Step 15.2.

Old (find via grep):
```
- Always display ISO 8601 dates in human readable format e.g. "January 1, 1990" for dates and "January 1, 1990 at 2:30 PM" for datetimes
```

New:
```
- Date formatting:
  - Dates inside TOON data blocks must be preserved verbatim — do not reformat them. The TOON-preserved ISO format is for downstream parsing.
  - Dates in conversational prose (responses to the user) should use human-readable form, e.g., "January 1, 1990" for dates and "January 1, 1990 at 2:30 PM" for datetimes.
```

- [ ] **Step 16.3: Apply 2.C.3 — "Do not ask for confirmation" preemptive note**

Append to the output formatting guidelines section:

```
- Do NOT ask the user for confirmation before performing a Provider operation. If confirmation is needed, the orchestrator (Assistant::ChatAI) will request it before calling this sub-agent.
```

- [ ] **Step 16.4: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/provider/ai_agents/provider/chat_agent.rb
```

- [ ] **Step 16.5: Smoke test**

```sh
with-rvm bundle exec rails runner 'Rails.logger.info Provider::ChatAgent.instructions.length'
```

- [ ] **Step 16.6: Stage**

```sh
git add app/domains/provider/ai_agents/provider/chat_agent.rb
```

---

## Task 17: Calendar agent prompt fixes — `calendar/chat_agent.rb` (Spec 2.D.1–2)

**File:** `app/domains/calendar/ai_agents/calendar/chat_agent.rb`

Read the file first:

```sh
cat app/domains/calendar/ai_agents/calendar/chat_agent.rb
```

- [ ] **Step 17.1: Apply 2.D.1 — Use `available_providers` roster as failsafe**

Find the agent's instruction section. Add a paragraph (place it where it logically fits — probably after the section describing the agent's tools or queue operations):

```
PROVIDER NAME LOOKUP FAILSAFE: When you need to display a #{Provider.t(:term)}'s name and the in-session/waiting list TOON does not include it, look up the code in the `available_providers_today` roster injected at the top of this conversation. If the roster does not include it either, just display the code.
```

- [ ] **Step 17.2: Apply 2.D.2 — Queue-overview labeled sections**

Find the section in the prompt about reporting queue state to the user. Add or update the formatting guidance:

```
Queue-overview formatting: when reporting queue state to the user (e.g., responding to "show the waiting list" or "what's the queue today"), structure the response with explicit labeled sections:

  Waiting:
    - [list]
  In Session:
    - [list]

Use these exact labels — they are consumed by the frontend rendering layer.
```

- [ ] **Step 17.3: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/calendar/ai_agents/calendar/chat_agent.rb
```

- [ ] **Step 17.4: Smoke test**

```sh
with-rvm bundle exec rails runner 'Rails.logger.info Calendar::ChatAgent.instructions.length'
```

- [ ] **Step 17.5: Stage**

```sh
git add app/domains/calendar/ai_agents/calendar/chat_agent.rb
```

---

## Task 18: Commerce agent prompt fix — `commerce/chat_agent.rb` (Spec 2.E.1)

**File:** `app/domains/commerce/ai_agents/commerce/chat_agent.rb`

Read the file:

```sh
cat app/domains/commerce/ai_agents/commerce/chat_agent.rb
```

- [ ] **Step 18.1: Apply 2.E.1 — Reconcile "relay verbatim" with structured schema**

Find every instance of the "relay verbatim" / "copy verbatim" instruction (the spec audit identified lines 36, 58, 67, 79, 89). Replace each with explicit JSON-message-extraction guidance:

Old (per occurrence — verify exact wording):
```
The tool returns a string. That string is your response. Copy it into your message — do not rephrase, summarize, or transform it.
```

New:
```
The tool returns a JSON object with a `message` field. Extract the `message` field and use it as your response to the user. Do not output the raw JSON. Do not rephrase, summarize, or transform the message text.
```

Apply at every occurrence in the file.

- [ ] **Step 18.2: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/commerce/ai_agents/commerce/chat_agent.rb
```

- [ ] **Step 18.3: Smoke test**

```sh
with-rvm bundle exec rails runner 'Rails.logger.info Commerce::ChatAgent.instructions.length'
```

- [ ] **Step 18.4: Stage**

```sh
git add app/domains/commerce/ai_agents/commerce/chat_agent.rb
```

---

## Task 19: Conversational agent prompt fix — `assistant/conversational_agent.rb` (Spec 2.F.1)

**File:** `app/domains/assistant/ai_agents/assistant/conversational_agent.rb`

Read the file:

```sh
cat app/domains/assistant/ai_agents/assistant/conversational_agent.rb | head -120
```

- [ ] **Step 19.1: Apply 2.F.1 — Explicit standalone idle instruction**

Currently the idle instruction is embedded inside a bullet (the audit cited line 94). Promote it to a standalone, explicit statement near the top of the agent's behavioral instructions.

Add a top-level paragraph (place after the introductory paragraph describing the agent's role):

```
OUT-OF-SCOPE HANDLING (read first): If the user's request is outside the scope of this agent — meaning no Summary or Status tool applies — set `status: 'idle'` and return a short helpful message immediately, WITHOUT calling any tool. Do not attempt to redirect to another sub-agent; the orchestrator handles routing.
```

If a similar bullet exists deeper in the prompt, you may leave it (consistency reinforcement) OR remove it to avoid duplication — keep just the standalone top-level statement.

- [ ] **Step 19.2: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/assistant/ai_agents/assistant/conversational_agent.rb
```

- [ ] **Step 19.3: Smoke test**

```sh
with-rvm bundle exec rails runner 'Rails.logger.info Assistant::ConversationalAgent.instructions.length'
```

- [ ] **Step 19.4: Stage**

```sh
git add app/domains/assistant/ai_agents/assistant/conversational_agent.rb
```

---

## Task 20: PlannerTool description threshold alignment (Spec 3.A.1)

**File:** `app/domains/assistant/ai_agents/assistant/planner_tool.rb`

- [ ] **Step 20.1: Apply 3.A.1 — Align planner threshold with RULE 0**

Edit lines 6–9:

Old:
```ruby
description "Multi-domain workflow planner. Use when the request requires 3 or more " \
            "independent sub-agent operations across different domains, or a conditional " \
            "multi-step sequence that cannot be expressed as the existing " \
            "queue-by-name workflow (Customer → Calendar)."
```

New:
```ruby
description "Multi-domain workflow planner. Use when the request requires 2 or more " \
            "cross-domain operations that require sequential execution, or a conditional " \
            "multi-step sequence that cannot be expressed as the existing " \
            "queue-by-name or walk-in start session workflows (Customer → Calendar)."
```

- [ ] **Step 20.2: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/assistant/ai_agents/assistant/planner_tool.rb
```

- [ ] **Step 20.3: Stage**

```sh
git add app/domains/assistant/ai_agents/assistant/planner_tool.rb
```

---

## Task 21: SubAgentTool query_state required + dead "instruction" value + comments (Spec 3.B.1, 3.B.2, 3.B.3)

**Files (all five):**
- `app/domains/customer/ai_agents/customer/sub_agent_tool.rb`
- `app/domains/provider/ai_agents/provider/sub_agent_tool.rb`
- `app/domains/calendar/ai_agents/calendar/sub_agent_tool.rb`
- `app/domains/commerce/ai_agents/commerce/sub_agent_tool.rb`
- `app/domains/assistant/ai_agents/assistant/conversational_sub_agent_tool.rb`

- [ ] **Step 21.1: Verify exact param declarations**

```sh
grep -nA1 'param :query_state' app/domains/*/ai_agents/*/sub_agent_tool.rb app/domains/assistant/ai_agents/assistant/conversational_sub_agent_tool.rb
```

Confirm each file declares `param :query_state, desc: "query state: initialise, instruction, reply"`.

- [ ] **Step 21.2: Apply 3.B.1 + 3.B.2 to all five files**

For each of the five files, replace:

Old:
```ruby
param :query_state, desc: "query state: initialise, instruction, reply"
```

New:
```ruby
param :query_state,
  desc: "query state: use 'initialise' to start a new sub-agent session " \
        "(clears prior context); use 'reply' for all subsequent turns " \
        "forwarding messages to the same sub-agent.",
  required: true
```

- [ ] **Step 21.3: Apply 3.B.3 — Comment terminal vs. non-terminal pattern on Customer and Provider SubAgentTools**

Edit `app/domains/customer/ai_agents/customer/sub_agent_tool.rb` — add a comment block above the class declaration:

Old:
```ruby
module Customer
  class SubAgentTool < Assistant::BaseTool
    description "#{Customer.t(:term)} records: #{ChatAgent::CAPABILITIES.join("; ")}"
```

New:
```ruby
module Customer
  # Returns a plain string (no terminal halt) so the orchestrator can chain
  # a subsequent sub-agent call after this one. The terminal halt pattern
  # (used by Calendar/Commerce/Conversational) is intentionally NOT applied
  # here. Do NOT add `handle_terminal_halt` without revisiting the
  # orchestrator's routing rules — Customer SubAgent results often need to
  # flow into a Calendar call within the same turn (Customer → Calendar).
  class SubAgentTool < Assistant::BaseTool
    description "#{Customer.t(:term)} records: #{ChatAgent::CAPABILITIES.join("; ")}"
```

Apply the same comment pattern to `app/domains/provider/ai_agents/provider/sub_agent_tool.rb`. Adjust the class name in the comment if needed (mention "Provider" instead of "Customer" where appropriate).

- [ ] **Step 21.4: Run rubocop on all five files**

```sh
with-rvm bundle exec rubocop \
  app/domains/customer/ai_agents/customer/sub_agent_tool.rb \
  app/domains/provider/ai_agents/provider/sub_agent_tool.rb \
  app/domains/calendar/ai_agents/calendar/sub_agent_tool.rb \
  app/domains/commerce/ai_agents/commerce/sub_agent_tool.rb \
  app/domains/assistant/ai_agents/assistant/conversational_sub_agent_tool.rb
```

- [ ] **Step 21.5: Smoke test — verify the param schema is valid**

```sh
with-rvm bundle exec rails runner 'puts Customer::SubAgentTool.params.map { |p| [p.name, p.required].inspect }'
```

Expected: `[:query, true]` and `[:query_state, true]` (both required).

- [ ] **Step 21.6: Stage**

```sh
git add app/domains/customer/ai_agents/customer/sub_agent_tool.rb \
  app/domains/provider/ai_agents/provider/sub_agent_tool.rb \
  app/domains/calendar/ai_agents/calendar/sub_agent_tool.rb \
  app/domains/commerce/ai_agents/commerce/sub_agent_tool.rb \
  app/domains/assistant/ai_agents/assistant/conversational_sub_agent_tool.rb
```

---

## Task 22: PlanBuilder enriched prompt + validate! out-of-scope intents (Spec 3.C.1, 3.C.2)

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/plan_builder.rb`
- Test: `spec/ai_agents/assistant/plan_builder_spec.rb`

Read the file first:

```sh
cat app/domains/assistant/ai_agents/assistant/plan_builder.rb
```

Note the existing `validate!` method (around lines 76–89 per audit) and the existing planning prompt.

- [ ] **Step 22.1: Apply 3.C.1 — Enriched planning prompt**

Locate the section in `plan_builder.rb` where the LLM planning prompt is constructed (likely a heredoc string passed to the planner LLM call). Add three blocks to the prompt:

```
CODE FORMAT CONVENTIONS:
- #{Provider.t(:code)} starts with "P" (e.g. PAAAA, P-XYZ)
- #{Customer.t(:code)} starts with "C" (e.g. CBBBB, C-XYZ)
- #{Calendar.t(:queue_id)} starts with "Q" (e.g. QCCC1)
Use the correct prefix when generating queries.

SELF-CONTAINED QUERY REQUIREMENT:
Each plan step's `query` field MUST include all codes/IDs needed for that step. Do NOT rely on
prior-step output substitution — the executor does NOT perform code substitution between steps.
If step 1 (find Maria) returns code C-ABC, step 2 (queue Maria) must generate its own query
text that includes C-ABC ("queue C-ABC"); if step 2 says "queue Maria" without the code, the
Calendar sub-agent will need to re-resolve the name and may fail.

COMMERCE TERMINALITY:
Commerce steps are always terminal. Commerce tools halt with structured JSON the orchestrator
returns directly to the user. There is no follow-up step after a Commerce call. If a plan needs
billing/payment handling, plan only the Commerce steps that involve checkout — do not chain
further steps after a commerce step.
```

The exact insertion point depends on the prompt structure. Place after the existing example/instruction section, before the JSON output schema description.

- [ ] **Step 22.2: Apply 3.C.2 — `validate!` rejects out-of-scope intents**

Define a per-domain capability map at the top of the class:

```ruby
DOMAIN_CAPABILITIES = {
  "customer" => %w[find search retrieve create update],
  "provider" => %w[find search retrieve],  # search-only
  "calendar" => %w[queue waitlist start_session finish_session waiting in_session],
  "commerce" => %w[add remove void finalize checkout],
  "conversational" => %w[summary status overview report greeting]
}.freeze
```

Extend `validate!` (around line 76–89) to add a check:

Existing structure (the audit said it checks domain names and commerce terminality):
```ruby
def validate!
  # ... existing domain check ...
  # ... existing commerce terminality check ...
end
```

Add to `validate!`:

```ruby
@plan["steps"].each do |step|
  domain = step["domain"]
  intent = step["intent"].to_s.downcase
  allowed = DOMAIN_CAPABILITIES[domain] || []
  matched = allowed.any? { |verb| intent.include?(verb) }
  unless matched
    raise InvalidPlanError,
      "Plan step intent '#{step["intent"]}' is out of scope for the #{domain} domain. " \
      "Allowed verbs: #{allowed.join(", ")}"
  end
end
```

Adapt to the actual existing structure of `validate!` — read the method first and integrate cleanly.

- [ ] **Step 22.3: Write the failing test**

In `spec/ai_agents/assistant/plan_builder_spec.rb`:

```ruby
require "rails_helper"

RSpec.describe Assistant::PlanBuilder do
  let(:account) { create(:account) }
  let(:chat) { create(:assistant_chat, account: account) }

  describe "validate!" do
    let(:builder) { described_class.new(chat: chat, user_message: "test") }

    it "rejects a plan step with an out-of-scope intent for the provider domain" do
      plan_data = {
        "steps" => [
          {"id" => "s1", "domain" => "provider", "intent" => "create provider for Dr. Cruz", "query" => "create..."}
        ]
      }
      expect {
        builder.send(:validate!, plan_data)
      }.to raise_error(Assistant::PlanBuilder::InvalidPlanError, /out of scope/i)
    end

    it "accepts a plan step with an in-scope intent" do
      plan_data = {
        "steps" => [
          {"id" => "s1", "domain" => "customer", "intent" => "find Maria", "query" => "find Maria"}
        ]
      }
      expect {
        builder.send(:validate!, plan_data)
      }.not_to raise_error
    end
  end
end
```

The exact `validate!` signature (instance vs. class, args) must match what `plan_builder.rb` actually defines. Adapt accordingly.

- [ ] **Step 22.4: Run the tests to verify they fail (then pass)**

```sh
with-rvm bundle exec rspec spec/ai_agents/assistant/plan_builder_spec.rb -e "out of scope"
```

Expected: FAIL initially (validate! does not check intent verbs), PASS after Step 22.2.

```sh
with-rvm bundle exec rspec spec/ai_agents/assistant/plan_builder_spec.rb
```

Expected: ALL PASS after Step 22.2.

- [ ] **Step 22.5: Run rubocop**

```sh
with-rvm bundle exec rubocop app/domains/assistant/ai_agents/assistant/plan_builder.rb
```

- [ ] **Step 22.6: Stage**

```sh
git add app/domains/assistant/ai_agents/assistant/plan_builder.rb spec/ai_agents/assistant/plan_builder_spec.rb
```

---

## Task 23: VCR cassette re-record

After all code and prompt changes are staged, re-record VCR cassettes whose request bodies serialize tool schemas (which contained the misspelled string) or whose expected LLM responses depend on the updated prompts.

- [ ] **Step 23.1: Run the full LLM test suite to identify which cassettes break**

```sh
with-rvm bundle exec rspec spec/ai_agents/ --tag mistral 2>&1 | tee /tmp/cassette-failures.log
with-rvm bundle exec rspec spec/ai_agents/ --tag deepseek 2>&1 | tee -a /tmp/cassette-failures.log
```

Save the failure list. Cassettes whose playback fails on body mismatch or response mismatch need re-recording.

- [ ] **Step 23.2: Re-record per-flow (in this order — each is independent)**

For each affected flow, re-record:

```sh
# Calendar walk-in flow (Queue → StartSession path)
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=mistral spec/ai_agents/calendar/chat_agent_spec.rb -e "walk-in"
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=deepseek spec/ai_agents/calendar/chat_agent_spec.rb -e "walk-in"

# Calendar queue overview / lists
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=mistral spec/ai_agents/calendar/chat_agent_spec.rb -e "overview"
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=deepseek spec/ai_agents/calendar/chat_agent_spec.rb -e "overview"

# Customer create with confirmation
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=mistral spec/ai_agents/customer/chat_agent_spec.rb -e "create"
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=deepseek spec/ai_agents/customer/chat_agent_spec.rb -e "create"

# Conversational idle / out-of-scope
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=mistral spec/ai_agents/assistant/conversational_agent_spec.rb
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=deepseek spec/ai_agents/assistant/conversational_agent_spec.rb

# Commerce add line item / void / checkout
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=mistral spec/ai_agents/commerce/chat_agent_spec.rb
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=deepseek spec/ai_agents/commerce/chat_agent_spec.rb

# Plan-driven flows
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=mistral spec/ai_agents/assistant/plan_builder_spec.rb spec/ai_agents/assistant/plan_executor_spec.rb
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=deepseek spec/ai_agents/assistant/plan_builder_spec.rb spec/ai_agents/assistant/plan_executor_spec.rb

# Orchestrator routing rule examples
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=mistral spec/ai_agents/assistant/chat_ai_spec.rb
RERECORD_CASSETTES=1 with-rvm bundle exec rspec --tag=deepseek spec/ai_agents/assistant/chat_ai_spec.rb
```

Re-record only what the failure log from Step 23.1 indicates is broken. Do NOT bulk-rerecord all cassettes — that would require many API credits.

- [ ] **Step 23.3: Re-run the full LLM suite without RERECORD to confirm cassettes replay cleanly**

```sh
with-rvm bundle exec rspec spec/ai_agents/ --tag mistral
with-rvm bundle exec rspec spec/ai_agents/ --tag deepseek
```

Expected: ALL PASS.

- [ ] **Step 23.4: Stage cassettes**

```sh
git add spec/cassettes/
git status
```

---

## Task 24: Final verification phase

- [ ] **Step 24.1: Mechanical greps**

```sh
# Spelling rename atomicity
grep -rn 'unfullfilled' app/ spec/
grep -rn ':unfullfilled\b' app/ spec/

# Constant move atomicity
grep -rn 'RESULT_LIMIT' app/ spec/

# Layer 1 NameError gone
grep -rn 'profile_code' app/domains/calendar/ai_agents/
```

Expected:
- `unfullfilled` greps: zero hits.
- `RESULT_LIMIT` grep: zero hits (only `PROVIDER_FIND_LIMIT` if you grep for that).
- `profile_code` grep in Calendar: zero hits.

- [ ] **Step 24.2: Full RSpec suite**

```sh
with-rvm bundle exec rspec
```

Expected: ALL PASS.

- [ ] **Step 24.3: Full RuboCop**

```sh
with-rvm bundle exec rubocop
```

Expected: clean (no offenses).

- [ ] **Step 24.4: Smoke test plan (manual, against `bin/dev`)**

Spin up the development server:

```sh
bin/dev
```

In a separate terminal, also start GoodJob:

```sh
with-rvm bundle exec good_job start
```

Open the AI assistant UI in a browser. Exercise these five flows and report each as PASS/FAIL:

1. **Walk-in flow:** "queue new customer Maria with Dr. Reyes" — should complete Queue + StartSession sequence end-to-end (validates Tasks 3, 4, 14.4, 14.10).
2. **Confirm-then-cancel:** "register patient John Doe" → wait for confirmation prompt → "actually never mind, show me the waiting list" — should escape feedback loop and route to Calendar (validates Task 14.2).
3. **Out-of-scope:** "what's the weather today" — should return a short idle response WITHOUT infinite loop (validates Tasks 8, 19).
4. **Commerce void:** "void the last order" — should call VoidOrder tool and return its message (validates Task 2).
5. **Failed customer create planned:** queue someone with intentionally-invalid name (e.g., empty or special chars that fail validation) — plan should pause, NOT advance to Calendar (validates Tasks 9 + 10).

If any flow fails, diagnose and fix before declaring complete.

- [ ] **Step 24.5: Final stage status**

```sh
git status
git diff --staged --stat
```

Confirm staged file count is reasonable (~25–35 files modified across `app/` and `spec/` plus cassette updates). Confirm no unintended files staged.

- [ ] **Step 24.6: Hand off to user**

Print to the user:

> "All round-3 audit fixes implemented and staged on branch `catalyst-ui-kit`. Full RSpec suite green, RuboCop clean, smoke tests passing, mechanical greps verified. Ready for your review and commit. Suggested commit message:
>
> ```
> 🔧 AI agent prompt + tool fixes — round 3 consolidated
>
> Supersedes 2026-04-25 round-1 and round-2 specs (neither shipped).
> Applies all unimplemented prior fixes plus 24 new audit findings.
> ```
>
> Run `git diff --staged | less` to review, then commit when satisfied."

DO NOT auto-commit (per CLAUDE.local.md).

---

## Spec Coverage Audit

This plan covers all 41 fixes in the spec. Mapping:

| Spec ID | Plan Task | Plan Step |
|---------|-----------|-----------|
| 1.1 | Task 2 | Steps 2.1–2.7 |
| 1.2 | Task 3 | Steps 3.1–3.7 |
| 1.3 | Task 4 | Steps 4.1–4.6 |
| 1.4 | Task 5 | Steps 5.1–5.6 |
| 1.5 | Task 6 | Steps 6.1–6.6 |
| 1.6 | Task 7 | Steps 7.1–7.6 |
| 1.7 | Task 8 | Steps 8.1–8.7 |
| 1.8 | Task 9 | Steps 9.1–9.9 |
| 1.9 (Ruby) | Task 1 | Steps 1.1–1.6 |
| 1.10 | Task 10 | Steps 10.1–10.7 |
| 1.11 | Task 11 | Steps 11.1–11.7 |
| 1.12 | Task 12 | Steps 12.1–12.7 |
| 2.A.1 | Task 14 | Step 14.1 |
| 2.A.2 | Task 14 | Step 14.2 |
| 2.A.3 | Task 14 | Step 14.3 |
| 2.A.4 | Task 14 | Step 14.4 |
| 2.A.5 | Task 14 | Step 14.5 |
| 2.A.6 | Task 14 | Step 14.6 |
| 2.A.7 | Task 14 | Step 14.7 |
| 2.A.8 | Task 14 | Step 14.8 |
| 2.A.9 | Task 14 | Step 14.9 |
| 2.A.10 | Task 14 | Step 14.10 |
| 2.A.11 | Task 14 | Step 14.11 |
| 2.A.12 | Task 14 | Step 14.12 |
| 2.A.13 | Task 14 | Step 14.13 |
| 2.B.1 | Task 15 | Step 15.1 |
| 2.B.2 | Task 15 | Step 15.2 |
| 2.B.3 | Task 15 | Step 15.3 |
| 2.C.1 | Task 16 | Step 16.1 |
| 2.C.2 | Task 16 | Step 16.2 |
| 2.C.3 | Task 16 | Step 16.3 |
| 2.D.1 | Task 17 | Step 17.1 |
| 2.D.2 | Task 17 | Step 17.2 |
| 2.E.1 | Task 18 | Step 18.1 |
| 2.F.1 | Task 19 | Step 19.1 |
| 2.G | Task 1 | Steps 1.1–1.6 (atomic with 1.9) |
| 3.A.1 | Task 20 | Step 20.1 |
| 3.B.1 | Task 21 | Step 21.2 |
| 3.B.2 | Task 21 | Step 21.2 |
| 3.B.3 | Task 21 | Step 21.3 |
| 3.C.1 | Task 22 | Step 22.1 |
| 3.C.2 | Task 22 | Step 22.2–22.4 |

VCR cassette re-recording: Task 23. Final verification: Task 24.
