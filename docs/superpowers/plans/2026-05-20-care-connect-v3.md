# Care Connect v3 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace v2's state-machine agent system with an LLM-orchestrated tool-use architecture: one `RubyLLM::Agent` orchestrator, ~9 atomic tool classes, regex-anchored confirm gate, dual LLM providers (Mistral Small for classification + DeepSeek for orchestration).

**Architecture:** `ChatAskJob → Assistant::Orchestrator → CategoryClassifier (Mistral) → ConfirmGate → OrchestratorAgent (RubyLLM::Agent) → DeepSeek tool-use loop → 9 tools (read/write) → AR mutations`. Per-turn dynamic system prompt + tool slicing via Agent's `instructions do...end` and `tools do...end` blocks. v2 is removed entirely.

**Tech Stack:** Ruby on Rails 8, ruby_llm 1.14.1 + ruby_llm-schema, Mistral Small (classifier), DeepSeek v4 Pro (orchestrator), VectorEmbedding+hybrid_search (BM25+pgvector), GoodJob, RSpec+VCR+FactoryBot, ros-apartment multi-tenancy.

**Spec:** `docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`

---

## File structure

### Files to create

```
app/domains/assistant/services/assistant/
├── orchestrator.rb                      Assistant::Orchestrator
├── orchestrator_agent.rb                Assistant::OrchestratorAgent (RubyLLM::Agent)
├── category_classifier.rb               Assistant::CategoryClassifier
├── confirm_gate.rb                      Assistant::ConfirmGate
├── prompt_builder.rb                    Assistant::PromptBuilder (constants)
├── tool_registry.rb                     Assistant::ToolRegistry
├── session_store.rb                     Assistant::SessionStore
├── broadcaster.rb                       Assistant::Broadcaster
└── tools/
    ├── find_customer.rb                 Assistant::Tools::FindCustomer
    ├── create_customer.rb               Assistant::Tools::CreateCustomer
    ├── update_customer.rb               Assistant::Tools::UpdateCustomer
    ├── find_provider.rb                 Assistant::Tools::FindProvider
    ├── find_service.rb                  Assistant::Tools::FindService
    ├── list_queue.rb                    Assistant::Tools::ListQueue
    ├── queue_customer.rb                Assistant::Tools::QueueCustomer
    ├── start_walk_in_session.rb         Assistant::Tools::StartWalkInSession
    └── finish_session.rb                Assistant::Tools::FinishSession

config/initializers/ruby_llm.rb          DeepSeek provider registration

spec/domains/assistant/
├── orchestrator_spec.rb
├── orchestrator_agent_smoke_spec.rb
├── category_classifier_spec.rb
├── confirm_gate_spec.rb
├── prompt_builder_spec.rb
├── tool_registry_spec.rb
├── session_store_spec.rb
├── broadcaster_spec.rb
└── tools/
    └── (one spec per tool)

spec/features/assistant/
└── v3_orchestrator_flows_spec.rb

docs/adr/0014-llm-orchestrator-architecture.md
```

### Files to move/rename

| From | To | Constant rename |
|---|---|---|
| `app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb` | `app/domains/assistant/services/assistant/session_orchestrator.rb` | `Assistant::AI::SessionOrchestrator` → `Assistant::SessionOrchestrator` |

### Files to delete

All of `app/domains/assistant/ai_agents/` (entire v2 namespace), `app/domains/assistant/base_agent.rb`, `app/domains/assistant/needs_clarification.rb`, `spec/domains/assistant/ai_agents/`, `spec/cassettes/assistant/ai/`, `spec/support/llm_chat.rb`. Detailed list in Task 2.

### Files to modify

| File | Change |
|---|---|
| `app/jobs/assistant/chat_ask_job.rb` | Replace v2 Router call with `Assistant::Orchestrator.call(chat:, message:)` |
| `app/models/assistant/chat.rb` (= `app/domains/assistant/models/assistant/chat.rb`) | Verify no `active_agent` helpers; strip if present |
| `app/domains/assistant/ARCHITECTURE.md` | Full rewrite for v3 |
| `CLAUDE.md` | Rewrite "AI Agents" section |
| `docs/adr/0013-task-scoped-agent-architecture.md` | Amend header with "Superseded by 0014" |

---

## Convention notes

- **Branch:** all work on `care-connect-v3-agent`.
- **Ruby invocation:** every Ruby command goes through `with-rvm` (see `~/CLAUDE.md`). Example: `with-rvm bin/rspec spec/domains/assistant/confirm_gate_spec.rb`.
- **Commit policy:** user runs all git commits. After each task, *stage* the files (`git add`) and present suggested commit messages — the user commits.
- **Multi-tenancy:** specs run in the `acme-test-01` tenant set up by `spec/support/database_cleaner.rb`. No manual `Apartment.switch!` needed in specs.
- **VCR re-record:** `RERECORD_CASSETTES=1 with-rvm bin/rspec --tag <mistral|deepseek> <path>`.
- **Cassette tagging:** Mistral cassettes → `:mistral`; DeepSeek cassettes → `:deepseek`; specs that hit both → both tags.

---

## Task 1: Spike — DeepSeek provider + re-instantiation safety

**Files:**
- Create: `config/initializers/ruby_llm.rb`
- Create: `spec/domains/assistant/orchestrator_agent_smoke_spec.rb`
- Create: a throwaway `Assistant::Tools::SpikeEcho` tool (deleted at task end) for the smoke test

**Purpose:** Validate (a) DeepSeek provider registration, (b) tool-use loop runs end-to-end, (c) two consecutive `OrchestratorAgent.new(chat: same_chat, ...)` calls don't leak tools or instructions across turns. Resolves spec Open Item 5.

- [ ] **Step 1: Add DeepSeek provider initializer**

Create `config/initializers/ruby_llm.rb`:

```ruby
# frozen_string_literal: true

RubyLLM.configure do |config|
  config.openai_api_base = "https://api.deepseek.com/v1"
  config.openai_api_key  = ENV.fetch("DEEPSEEK_API_KEY", nil)
end
```

Note: ruby_llm 1.14.1 supports OpenAI-compatible endpoints via the `openai_*` config keys; DeepSeek is OpenAI-compatible at `https://api.deepseek.com/v1`. If your existing initializer already configures Mistral, append the DeepSeek block — don't replace.

Verify by inspecting `Gemfile.lock` line `ruby_llm (1.14.1)`. If a separate `config/initializers/ruby_llm.rb` already exists for Mistral, merge — do not overwrite.

- [ ] **Step 2: Verify `with-rvm` is available**

Run: `which with-rvm`
Expected: prints a path under `~/bin/`.

Run: `with-rvm ruby --version`
Expected: prints the version from `.ruby-version` (3.3.7).

- [ ] **Step 3: Create throwaway spike tool**

Create `app/domains/assistant/services/assistant/tools/spike_echo.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class SpikeEcho < RubyLLM::Tool
      description "Echo back the given message. Used only for the v3 wiring spike."
      param :message, type: :string, required: true, desc: "text to echo"

      def self.read?  = true
      def self.write? = false

      def execute(message:)
        { echoed: message }
      end
    end
  end
end
```

- [ ] **Step 4: Write the smoke spec**

Create `spec/domains/assistant/orchestrator_agent_smoke_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "OrchestratorAgent spike", :deepseek do
  let(:chat) { create(:assistant_chat) }

  it "completes a single tool-use turn against DeepSeek v4 Pro",
     vcr: { cassette_name: "assistant/orchestrator_agent_smoke/single_tool_turn" } do
    agent_class = Class.new(RubyLLM::Agent) do
      chat_model "Assistant::Chat"
      model "deepseek-v4-pro"

      instructions "You are a test assistant. Call the echo tool with the user's message verbatim."

      tools { [Assistant::Tools::SpikeEcho] }
    end

    agent = agent_class.new(chat: chat, persist_instructions: false)
    response = agent.ask("hello world")

    expect(response).to respond_to(:content)
    expect(response.content).to be_a(String)
  end

  it "does not leak tools across re-instantiations on the same chat",
     vcr: { cassette_name: "assistant/orchestrator_agent_smoke/no_tool_leak" } do
    agent_a = Class.new(RubyLLM::Agent) do
      chat_model "Assistant::Chat"
      model "deepseek-v4-pro"
      instructions "You are a test assistant."
      tools { [Assistant::Tools::SpikeEcho] }
    end

    agent_b = Class.new(RubyLLM::Agent) do
      chat_model "Assistant::Chat"
      model "deepseek-v4-pro"
      instructions "You are a test assistant."
      tools { [] }  # no tools this time
    end

    first = agent_a.new(chat: chat, persist_instructions: false)
    first.ask("first turn")

    second = agent_b.new(chat: chat, persist_instructions: false)
    second.ask("second turn")

    second_chat_tools = second.chat.tools
    expect(second_chat_tools).to be_empty,
      "Re-instantiating an Agent on the same chat with tools=[] should NOT inherit tools from a prior agent. " \
      "If this fails, switch to OrchestratorAgent.find(chat.id, **inputs) in Task 19."
  end
end
```

- [ ] **Step 5: Add `:deepseek` tag config + factory check**

Verify there's a `spec/factories/assistant/chat.rb` (or similar) — if not, create:

```ruby
# spec/factories/assistant/chat.rb
FactoryBot.define do
  factory :assistant_chat, class: "Assistant::Chat" do
    association :account
    model { "deepseek-v4-pro" }
  end
end
```

Verify VCR config in `spec/rails_helper.rb` filters `DEEPSEEK_API_KEY` from cassettes (in addition to existing Mistral). If not, add:

```ruby
VCR.configure do |c|
  c.filter_sensitive_data("<DEEPSEEK_API_KEY>") { ENV["DEEPSEEK_API_KEY"] }
end
```

- [ ] **Step 6: Run the smoke spec with cassette recording**

Run: `DEEPSEEK_API_KEY=<your-key> RERECORD_CASSETTES=1 with-rvm bin/rspec spec/domains/assistant/orchestrator_agent_smoke_spec.rb`
Expected: both examples PASS. New cassettes appear at `spec/cassettes/assistant/orchestrator_agent_smoke/`.

If the second example fails (tool leak detected): note this prominently and switch all Task 19 + Task 20 `OrchestratorAgent.new(chat:, ...)` calls to `OrchestratorAgent.find(chat.id, **inputs)`. Document the finding in Task 19's notes.

- [ ] **Step 7: Re-run without recording to confirm cassettes replay**

Run: `with-rvm bin/rspec spec/domains/assistant/orchestrator_agent_smoke_spec.rb`
Expected: both examples PASS using the recorded cassettes.

- [ ] **Step 8: Delete the spike tool — but keep the cassettes for regression**

Delete `app/domains/assistant/services/assistant/tools/spike_echo.rb`.

Update the smoke spec to keep validating DeepSeek connectivity but stop referencing `SpikeEcho`. Rewrite using one of the real tools we'll build later — comment out the spec for now with `pending "rewrite after Task 8 (FindCustomer)"`.

Actually, simpler: leave `spike_echo.rb` in place for the duration of the plan. We delete both file + spec in Task 23 (docs/cleanup). Note this in Task 23.

- [ ] **Step 9: Stage and propose commit**

Run:
```
git add config/initializers/ruby_llm.rb
git add app/domains/assistant/services/assistant/tools/spike_echo.rb
git add spec/domains/assistant/orchestrator_agent_smoke_spec.rb
git add spec/cassettes/assistant/orchestrator_agent_smoke/
git status
```

Suggested commit message: `🌱 Task 1: DeepSeek provider + re-instantiation spike`

---

## Task 2: v2 sunset — delete all v2 files

**Files:**
- Delete: entire `app/domains/assistant/ai_agents/` directory **EXCEPT** `session_orchestrator.rb` (handled in Task 3)
- Delete: `app/domains/assistant/base_agent.rb`
- Delete: `app/domains/assistant/needs_clarification.rb`
- Delete: `spec/domains/assistant/ai_agents/` (entire spec tree)
- Delete: `spec/cassettes/assistant/ai/` (entire v2 cassette tree)
- Delete: `spec/support/llm_chat.rb`
- Modify: `app/jobs/assistant/chat_ask_job.rb` (temporary stub — full wiring in Task 21)

- [ ] **Step 1: Verify what we're deleting**

Run: `ls app/domains/assistant/ai_agents/assistant/ai/`
Expected: lists files including `router.rb`, `intent_classifier.rb`, `field_extractor.rb`, `planner.rb`, `planner_decomposer.rb`, `session_store.rb`, `broadcaster.rb`, `tool_executor.rb`, `out_of_scope.rb`, `overview.rb`, `session_orchestrator.rb`, `order_editor.rb`, and an `agents/` subdir with 9 files.

Run: `ls app/domains/assistant/`
Expected: includes `base_agent.rb` and `needs_clarification.rb`.

Run: `ls spec/domains/assistant/ai_agents/ spec/cassettes/assistant/ai/`
Expected: lists v2 spec + cassette directories.

- [ ] **Step 2: Move SessionOrchestrator OUT of the deletion zone first**

```bash
mkdir -p app/domains/assistant/services/assistant
mv app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb \
   app/domains/assistant/services/assistant/session_orchestrator.rb
```

Run: `ls app/domains/assistant/services/assistant/`
Expected: shows `session_orchestrator.rb` is now in `services/assistant/`.

This is just the file move — Task 3 renames the constant and updates references.

- [ ] **Step 3: Stub ChatAskJob to a no-op so deletion doesn't break the job class**

Open `app/jobs/assistant/chat_ask_job.rb` and view its current contents:

Run: `with-rvm bin/rails runner 'puts File.read("app/jobs/assistant/chat_ask_job.rb")'`

Replace the body of `perform` (or whatever the v2 entry method is) with a temporary stub that broadcasts a "v3 in progress" message. Example:

```ruby
# app/jobs/assistant/chat_ask_job.rb (TEMPORARY — Task 21 finalizes this)
module Assistant
  class ChatAskJob < ApplicationJob
    queue_as :default

    def perform(chat_id:, message:)
      chat = Assistant::Chat.find(chat_id)
      chat.messages.create!(role: :assistant,
                            content: "[v3 build in progress — assistant unavailable]")
    end
  end
end
```

Adjust the method signature if v2's version differs — preserve the existing one, just neuter the body.

- [ ] **Step 4: Delete the v2 ai_agents directory**

```bash
rm -rf app/domains/assistant/ai_agents/
rm -f  app/domains/assistant/base_agent.rb
rm -f  app/domains/assistant/needs_clarification.rb
```

Verify:
Run: `ls app/domains/assistant/`
Expected: directory `ai_agents/` is gone. `base_agent.rb` and `needs_clarification.rb` are gone.

- [ ] **Step 5: Delete v2 specs and cassettes**

```bash
rm -rf spec/domains/assistant/ai_agents/
rm -rf spec/cassettes/assistant/ai/
rm -f  spec/support/llm_chat.rb
```

Verify:
Run: `ls spec/domains/assistant/`
Expected: no `ai_agents/` directory.

- [ ] **Step 6: Run all specs to confirm nothing references v2**

Run: `with-rvm bin/rspec --fail-fast spec/domains/assistant/ spec/jobs/assistant/`
Expected: most specs PASS. Some may FAIL because they reference `Assistant::AI::*` constants — that's expected. The point of this step is to *surface* those references so we can fix or stub them.

Make a list of failing specs that reference v2 constants. For each:
- If the spec belongs to v2 (e.g. tests Router/IntentClassifier behaviors) — delete it
- If the spec belongs to an external-facing feature (e.g. webhook controller spec that calls ChatAskJob) — update its expectations to match the temporary stub from Step 3

The smoke spec from Task 1 must still pass.

- [ ] **Step 7: Run rubocop on the modified job**

Run: `with-rvm bin/rubocop app/jobs/assistant/chat_ask_job.rb`
Expected: PASS (or auto-correct if minor offenses).

- [ ] **Step 8: Stage and propose commit**

```
git add -A app/domains/assistant/
git add -A spec/domains/assistant/
git add -A spec/cassettes/assistant/
git add app/jobs/assistant/chat_ask_job.rb
git add spec/support/
git status
```

Suggested commit message: `🔥 Task 2: rip out v2 (Router/agents/planner/etc.), stub ChatAskJob`

---

## Task 3: Rename `SessionOrchestrator` to `Assistant::SessionOrchestrator`

**Files:**
- Modify: `app/domains/assistant/services/assistant/session_orchestrator.rb`
- Modify: any existing spec for SessionOrchestrator (search and rename references)

- [ ] **Step 1: View the moved file**

Run: `with-rvm bin/rails runner 'puts File.read("app/domains/assistant/services/assistant/session_orchestrator.rb")'`

Note the current constant: it's `Assistant::AI::SessionOrchestrator` (because v2 namespace).

- [ ] **Step 2: Edit the constant**

In `app/domains/assistant/services/assistant/session_orchestrator.rb`:

Change:
```ruby
module Assistant
  module AI
    class SessionOrchestrator
      # ... body ...
    end
  end
end
```

To:
```ruby
module Assistant
  class SessionOrchestrator
    # ... body unchanged ...
  end
end
```

The body (transactional create-event + create-order + attach-attendees logic) is unchanged — only the wrapping module changes.

- [ ] **Step 3: Find any specs that still reference `Assistant::AI::SessionOrchestrator`**

Run: `grep -rn "Assistant::AI::SessionOrchestrator" spec/ app/`
Expected: hits in any surviving spec files (most were deleted in Task 2; only the rare external one might remain).

For each hit: rename to `Assistant::SessionOrchestrator`.

- [ ] **Step 4: Write a minimal sanity spec for the rename (TDD discipline)**

If there's no existing spec for SessionOrchestrator, create `spec/domains/assistant/session_orchestrator_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::SessionOrchestrator do
  describe "constant resolution" do
    it "resolves under Assistant::, not Assistant::AI::" do
      expect(defined?(Assistant::SessionOrchestrator)).to eq("constant")
      expect(defined?(Assistant::AI::SessionOrchestrator)).to be_nil
    end
  end

  describe ".start" do
    let(:customer) { create(:customer_record) }
    let(:provider) { create(:provider_profile) }
    let(:service)  { create(:catalog_service) }

    it "creates the calendar event + commerce order in a single transaction" do
      expect {
        described_class.start(customer: customer, provider: provider, services: [service])
      }.to change(Calendar::Event, :count).by(1)
       .and change(Commerce::Order, :count).by(1)
    end
  end
end
```

If the existing v2 logic uses a different signature (e.g. takes IDs instead of records), adjust the spec accordingly. Read the current `SessionOrchestrator.start` (or equivalent) method to match.

- [ ] **Step 5: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/session_orchestrator_spec.rb`
Expected: PASS.

If failures point to missing AR factories (`customer_record`, `provider_profile`, `catalog_service`) — verify the factory names in `spec/factories/` and adjust the spec. Don't create new factories yet.

- [ ] **Step 6: Run rubocop**

Run: `with-rvm bin/rubocop app/domains/assistant/services/assistant/session_orchestrator.rb spec/domains/assistant/session_orchestrator_spec.rb`
Expected: PASS.

- [ ] **Step 7: Stage and propose commit**

```
git add app/domains/assistant/services/
git add spec/domains/assistant/session_orchestrator_spec.rb
git status
```

Suggested commit message: `♻️ Task 3: rename Assistant::AI::SessionOrchestrator → Assistant::SessionOrchestrator`

---

## Task 4: `Assistant::ConfirmGate`

**Files:**
- Create: `app/domains/assistant/services/assistant/confirm_gate.rb`
- Create: `spec/domains/assistant/confirm_gate_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/confirm_gate_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ConfirmGate do
  describe ".affirmative?" do
    it "matches bare 'yes'"       do expect(described_class.affirmative?("yes")).to be true end
    it "matches 'OK'"             do expect(described_class.affirmative?("OK")).to be true end
    it "matches 'sige'"           do expect(described_class.affirmative?("sige")).to be true end
    it "matches 'oo'"             do expect(described_class.affirmative?("oo")).to be true end
    it "matches 'yes.'"           do expect(described_class.affirmative?("yes.")).to be true end
    it "does not match 'yes and queue Bob'" do
      expect(described_class.affirmative?("yes and queue Bob")).to be false
    end
    it "does not match empty"     do expect(described_class.affirmative?("")).to be false end
    it "does not match 'no'"      do expect(described_class.affirmative?("no")).to be false end
  end

  describe ".negative?" do
    it "matches bare 'no'"        do expect(described_class.negative?("no")).to be true end
    it "matches 'cancel'"         do expect(described_class.negative?("cancel")).to be true end
    it "matches 'hindi'"          do expect(described_class.negative?("hindi")).to be true end
    it "does not match 'no, create Jane instead'" do
      expect(described_class.negative?("no, create Jane instead")).to be false
    end
    it "does not match 'yes'"     do expect(described_class.negative?("yes")).to be false end
  end

  describe ".confirmation_request?" do
    it "matches 'Confirm? (yes/no)'" do
      expect(described_class.confirmation_request?("Confirm? (yes/no)")).to be true
    end
    it "matches 'shall I proceed?'" do
      expect(described_class.confirmation_request?("Shall I proceed?")).to be true
    end
    it "matches 'should I create...'" do
      expect(described_class.confirmation_request?("Should I create the customer?")).to be true
    end
    it "does not match 'Found John Smith.'" do
      expect(described_class.confirmation_request?("Found John Smith.")).to be false
    end
  end

  describe ".evaluate" do
    let(:chat_with_pending) do
      build_stubbed(:assistant_chat,
                    ai_session: { "pending_action" => { "summary" => "Create John", "category" => "customer_ops" } })
    end
    let(:chat_idle) { build_stubbed(:assistant_chat, ai_session: {}) }

    it "returns :open when pending exists AND user message is affirmative" do
      expect(described_class.evaluate(chat_with_pending, "yes")).to eq(:open)
    end

    it "returns :closed when pending exists but message has trailing content" do
      expect(described_class.evaluate(chat_with_pending, "yes and queue Bob")).to eq(:closed)
    end

    it "returns :closed when no pending action" do
      expect(described_class.evaluate(chat_idle, "yes")).to eq(:closed)
    end

    it "returns :closed when message is negative" do
      expect(described_class.evaluate(chat_with_pending, "no")).to eq(:closed)
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/assistant/confirm_gate_spec.rb`
Expected: ALL FAIL with `uninitialized constant Assistant::ConfirmGate`.

- [ ] **Step 3: Implement the module**

Create `app/domains/assistant/services/assistant/confirm_gate.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module ConfirmGate
    module_function

    AFFIRMATIVE     = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i.freeze
    NEGATIVE        = /\A\s*(no|n|cancel|stop|wait|don't|huwag|hindi)\s*[.!]?\s*\z/i.freeze
    CONFIRM_REQUEST = /\b(confirm\??|yes\/no|y\/n|proceed\??|shall i|should i)\b/i.freeze

    def affirmative?(message)
      message.to_s.match?(AFFIRMATIVE)
    end

    def negative?(message)
      message.to_s.match?(NEGATIVE)
    end

    def confirmation_request?(text)
      text.to_s.match?(CONFIRM_REQUEST)
    end

    def evaluate(chat, user_message)
      return :closed unless chat.ai_session.is_a?(Hash) && chat.ai_session["pending_action"].present?
      return :closed unless affirmative?(user_message)

      :open
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify all pass**

Run: `with-rvm bin/rspec spec/domains/assistant/confirm_gate_spec.rb`
Expected: ALL PASS.

- [ ] **Step 5: Rubocop**

Run: `with-rvm bin/rubocop app/domains/assistant/services/assistant/confirm_gate.rb spec/domains/assistant/confirm_gate_spec.rb`
Expected: PASS.

- [ ] **Step 6: Stage**

```
git add app/domains/assistant/services/assistant/confirm_gate.rb
git add spec/domains/assistant/confirm_gate_spec.rb
```

Suggested commit message: `✨ Task 4: Assistant::ConfirmGate (regex-anchored gate + affirmative/negative)`

---

## Task 5: `Assistant::SessionStore`

**Files:**
- Create: `app/domains/assistant/services/assistant/session_store.rb`
- Create: `spec/domains/assistant/session_store_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/session_store_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::SessionStore do
  let(:chat) { create(:assistant_chat) }

  describe ".pending?" do
    it "is false when ai_session is empty" do
      chat.update!(ai_session: {})
      expect(described_class.pending?(chat)).to be false
    end

    it "is true when pending_action is set" do
      chat.update!(ai_session: { "pending_action" => { "summary" => "..." } })
      expect(described_class.pending?(chat)).to be true
    end
  end

  describe ".set_pending" do
    it "writes summary, category, and set_at to ai_session" do
      freeze_time = Time.utc(2026, 5, 20, 14, 23, 0)
      travel_to(freeze_time) do
        described_class.set_pending(chat, summary: "Create John", category: "customer_ops")
      end

      payload = chat.reload.ai_session["pending_action"]
      expect(payload["summary"]).to eq("Create John")
      expect(payload["category"]).to eq("customer_ops")
      expect(payload["set_at"]).to eq(freeze_time.iso8601)
    end

    it "truncates very long summaries to 200 chars" do
      long_text = "x" * 500
      described_class.set_pending(chat, summary: long_text, category: "customer_ops")
      expect(chat.reload.ai_session.dig("pending_action", "summary").length).to eq(200)
    end

    it "overwrites any prior pending_action" do
      chat.update!(ai_session: { "pending_action" => { "summary" => "old" } })
      described_class.set_pending(chat, summary: "new", category: "customer_ops")
      expect(chat.reload.ai_session.dig("pending_action", "summary")).to eq("new")
    end
  end

  describe ".clear_pending" do
    it "removes pending_action from ai_session" do
      chat.update!(ai_session: { "pending_action" => { "summary" => "..." } })
      described_class.clear_pending(chat)
      expect(chat.reload.ai_session).not_to have_key("pending_action")
    end

    it "is a no-op when there's no pending" do
      chat.update!(ai_session: {})
      expect { described_class.clear_pending(chat) }.not_to change { chat.reload.ai_session }
    end

    it "preserves other ai_session keys" do
      chat.update!(ai_session: { "pending_action" => { "summary" => "..." }, "other_key" => "kept" })
      described_class.clear_pending(chat)
      expect(chat.reload.ai_session).to eq({ "other_key" => "kept" })
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/assistant/session_store_spec.rb`
Expected: FAIL with `uninitialized constant Assistant::SessionStore`.

- [ ] **Step 3: Implement the module**

Create `app/domains/assistant/services/assistant/session_store.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module SessionStore
    module_function

    PENDING_KEY = "pending_action"

    def pending?(chat)
      chat.ai_session.is_a?(Hash) && chat.ai_session[PENDING_KEY].present?
    end

    def set_pending(chat, summary:, category:)
      payload = {
        "summary"  => summary.to_s.truncate(200),
        "category" => category.to_s,
        "set_at"   => Time.current.iso8601
      }
      current = chat.ai_session.is_a?(Hash) ? chat.ai_session : {}
      chat.update!(ai_session: current.merge(PENDING_KEY => payload))
    end

    def clear_pending(chat)
      return unless pending?(chat)

      chat.update!(ai_session: chat.ai_session.except(PENDING_KEY))
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify all pass**

Run: `with-rvm bin/rspec spec/domains/assistant/session_store_spec.rb`
Expected: ALL PASS.

- [ ] **Step 5: Rubocop + stage**

Run: `with-rvm bin/rubocop app/domains/assistant/services/assistant/session_store.rb spec/domains/assistant/session_store_spec.rb`

```
git add app/domains/assistant/services/assistant/session_store.rb
git add spec/domains/assistant/session_store_spec.rb
```

Suggested commit message: `✨ Task 5: Assistant::SessionStore (one-turn-sticky pending_action JSONB writer)`

---

## Task 6: `Assistant::PromptBuilder` constants

**Files:**
- Create: `app/domains/assistant/services/assistant/prompt_builder.rb`
- Create: `spec/domains/assistant/prompt_builder_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/prompt_builder_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::PromptBuilder do
  describe "BASE_PROMPT" do
    it "describes the salon/barbershop staff assistant role" do
      expect(described_class::BASE_PROMPT).to match(/salon|barbershop|spa/i)
      expect(described_class::BASE_PROMPT).to match(/staff assistant/i)
    end

    it "instructs to confirm writes" do
      expect(described_class::BASE_PROMPT).to match(/confirm/i)
    end

    it "instructs reads can run without confirmation" do
      expect(described_class::BASE_PROMPT).to match(/read/i)
    end

    it "does NOT embed today's date" do
      expect(described_class::BASE_PROMPT).not_to match(/2026|today's date/i)
    end

    it "does NOT embed organization name" do
      expect(described_class::BASE_PROMPT).not_to match(/organization|acme/i)
    end

    it "is frozen" do
      expect(described_class::BASE_PROMPT).to be_frozen
    end
  end

  describe "CONFIRMED_NUDGE" do
    it "has a %<summary>s format placeholder" do
      expect(described_class::CONFIRMED_NUDGE).to include("%<summary>s")
    end

    it "is frozen" do
      expect(described_class::CONFIRMED_NUDGE).to be_frozen
    end
  end

  describe "OUT_OF_SCOPE_REPLY" do
    it "explains the assistant's scope and refers users to the admin panel" do
      expect(described_class::OUT_OF_SCOPE_REPLY).to match(/admin panel/i)
    end

    it "is frozen" do
      expect(described_class::OUT_OF_SCOPE_REPLY).to be_frozen
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/assistant/prompt_builder_spec.rb`
Expected: FAIL with `uninitialized constant Assistant::PromptBuilder`.

- [ ] **Step 3: Implement the module**

Create `app/domains/assistant/services/assistant/prompt_builder.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module PromptBuilder
    BASE_PROMPT = <<~PROMPT.freeze
      You are the Care Connect staff assistant. You help staff manage customers,
      providers, and walk-in sessions in a salon/barbershop/spa.

      Rules:
      - Use the conversation history to remember IDs, codes, and prior context.
      - For WRITE actions: always summarize what you'll do and ask the user to
        confirm with "yes" before calling the tool. Never write without confirm.
      - READ tools (find_*, list_*) can be called freely without confirmation.
      - If the request is out of scope (deletion, payment capture, exports,
        refunds), refuse politely and explain what you CAN help with.
      - Be concise. Use customer/provider codes (C-XYZ, P-ABC) in replies.
    PROMPT

    CONFIRMED_NUDGE = <<~TEXT.freeze

      The user just confirmed the previous action: %<summary>s
      Execute it now using the appropriate write tool. Do not ask again.
    TEXT

    OUT_OF_SCOPE_REPLY = <<~TEXT.freeze
      I can't help with that. I can create / update / find customers, manage
      walk-in sessions, and the waiting queue. For other operations (delete,
      refunds, exports, payments), please use the admin panel.
    TEXT
  end
end
```

- [ ] **Step 4: Run the spec to verify all pass**

Run: `with-rvm bin/rspec spec/domains/assistant/prompt_builder_spec.rb`
Expected: ALL PASS.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/prompt_builder.rb
git add spec/domains/assistant/prompt_builder_spec.rb
```

Suggested commit message: `✨ Task 6: Assistant::PromptBuilder constants (BASE_PROMPT, CONFIRMED_NUDGE, OUT_OF_SCOPE_REPLY)`

---

## Task 7: `Assistant::CategoryClassifier` (Mistral)

**Files:**
- Create: `app/domains/assistant/services/assistant/category_classifier.rb`
- Create: `spec/domains/assistant/category_classifier_spec.rb`
- Create: `spec/cassettes/assistant/category_classifier/*.yml` (recorded against Mistral)

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/category_classifier_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::CategoryClassifier, :mistral do
  describe ".classify" do
    CASES = {
      "add John Smith"           => :customer_ops,
      "update Alice's phone"     => :customer_ops,
      "find Bob"                 => :customer_ops,
      "walk-in John with Alice"  => :session_ops,
      "queue Carl"               => :session_ops,
      "who's waiting?"           => :session_ops,
      "finish session S-ABC"     => :session_ops,
      "add John and queue him"   => :multi,
      "delete customer"          => :out_of_scope,
      "export today's sales"     => :out_of_scope
    }.freeze

    CASES.each do |message, expected|
      it "classifies #{message.inspect} as :#{expected}",
         vcr: { cassette_name: "assistant/category_classifier/#{expected}_#{message.parameterize}" } do
        expect(described_class.classify(message)).to eq(expected)
      end
    end

    it "defaults to :out_of_scope when ruby_llm raises" do
      allow(RubyLLM).to receive(:chat).and_raise(StandardError, "boom")
      expect(described_class.classify("anything")).to eq(:out_of_scope)
    end
  end

  describe "CATEGORIES" do
    it "contains exactly the four category symbols" do
      expect(described_class::CATEGORIES).to contain_exactly(:customer_ops, :session_ops, :multi, :out_of_scope)
    end
  end
end
```

- [ ] **Step 2: Run the spec to confirm it fails**

Run: `with-rvm bin/rspec spec/domains/assistant/category_classifier_spec.rb`
Expected: FAIL with `uninitialized constant Assistant::CategoryClassifier`.

- [ ] **Step 3: Implement the classifier**

Create `app/domains/assistant/services/assistant/category_classifier.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  class CategoryClassifier
    CATEGORIES = %i[customer_ops session_ops multi out_of_scope].freeze

    SYSTEM_PROMPT = <<~PROMPT.freeze
      Classify the user's request into ONE category:

      - customer_ops:  Create / update / find customers.
                       Examples: "add John", "update Alice's phone", "find Bob"
      - session_ops:   Walk-in sessions, queue, providers, services, viewing queue.
                       Examples: "walk-in John with Alice", "finish S-ABC",
                                 "queue Carl", "who's waiting?"
      - multi:         Spans both customer_ops AND session_ops.
                       Examples: "add John and queue him",
                                 "create Bob and start session with Alice"
      - out_of_scope:  Delete, payment capture, export, refund, anything else.

      Return ONLY the category via structured output.
    PROMPT

    class Schema < RubyLLM::Schema
      string :category, enum: CATEGORIES.map(&:to_s)
    end

    def self.classify(message)
      response = RubyLLM
        .chat(model: "mistral-small-latest", provider: :mistral, assume_model_exists: true)
        .with_instructions(SYSTEM_PROMPT)
        .with_schema(Schema)
        .ask(message)

      category = response.content[:category].to_sym
      CATEGORIES.include?(category) ? category : :out_of_scope
    rescue StandardError => e
      Rails.logger.warn("[Assistant::CategoryClassifier] #{e.class}: #{e.message}")
      :out_of_scope
    end
  end
end
```

- [ ] **Step 4: Record cassettes**

Run: `MISTRAL_API_KEY=<your-key> RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral spec/domains/assistant/category_classifier_spec.rb`
Expected: all examples PASS. Cassettes appear in `spec/cassettes/assistant/category_classifier/`.

If any classification cassette comes back with an unexpected category (e.g. Mistral classifies "queue Carl" as :customer_ops because it thinks "Carl" is a customer creation) — adjust the SYSTEM_PROMPT examples or the test case expected category. Re-record and re-run.

- [ ] **Step 5: Re-run without recording to confirm replay**

Run: `with-rvm bin/rspec spec/domains/assistant/category_classifier_spec.rb`
Expected: ALL PASS using recorded cassettes.

- [ ] **Step 6: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/category_classifier.rb
git add spec/domains/assistant/category_classifier_spec.rb
git add spec/cassettes/assistant/category_classifier/
```

Suggested commit message: `✨ Task 7: Assistant::CategoryClassifier (Mistral, structured output, 4 categories)`

---

## Task 8: `Assistant::Tools::FindCustomer` (read)

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/find_customer.rb`
- Create: `spec/domains/assistant/tools/find_customer_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/find_customer_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FindCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    context "with a matching name fragment" do
      let!(:john) { create(:customer_record, full_name: "John Smith") }

      it "returns the match with code, full_name, and contact info" do
        result = described_class.new.execute(query: "John")
        expect(result[:matches]).to be_an(Array)
        expect(result[:matches].first).to include(
          code: john.code,
          full_name: "John Smith"
        )
        expect(result[:matches].first).to have_key(:phone)
      end

      it "marks truncated: false when ≤5 results" do
        result = described_class.new.execute(query: "John")
        expect(result[:truncated]).to be false
      end
    end

    context "with no matches" do
      it "returns the no_matches error" do
        result = described_class.new.execute(query: "nobody-by-this-name")
        expect(result).to include(error: "no_matches")
        expect(result[:suggestion]).to be_present
      end
    end

    context "with more than 5 matches" do
      before { create_list(:customer_record, 6) { |c, i| c.update!(full_name: "Test User #{i}") } }

      it "returns at most 5 matches and marks truncated: true" do
        result = described_class.new.execute(query: "Test")
        expect(result[:matches].size).to be <= 5
        expect(result[:truncated]).to be true
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec, expect it to fail**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/find_customer_spec.rb`
Expected: FAIL with `uninitialized constant Assistant::Tools::FindCustomer`.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/find_customer.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class FindCustomer < RubyLLM::Tool
      description "Look up customers by name, code, or phone. Returns up to 5 matches."
      param :query, type: :string, required: true,
                    desc: "name fragment, code (e.g. C-XYZ), or phone digits"

      def self.read?  = true
      def self.write? = false

      def execute(query:)
        records = Customer::Record.hybrid_search(query, match: ["full_name"], limit: 6)
        if records.empty?
          return { error: "no_matches",
                   suggestion: "Try a wider search or check spelling" }
        end

        truncated = records.size > 5
        {
          matches: records.first(5).map { |c| payload(c) },
          truncated: truncated
        }
      end

      private

      def payload(customer)
        {
          id: customer.id,
          code: customer.code,
          full_name: customer.full_name,
          phone: safe_phone(customer),
          visits_count: customer.respond_to?(:visits_count) ? customer.visits_count : nil,
          last_visit_at: customer.respond_to?(:last_visit_at) ? customer.last_visit_at&.iso8601 : nil
        }
      end

      def safe_phone(customer)
        customer.contacts.number&.value
      rescue NoMethodError
        nil
      end
    end
  end
end
```

Notes for the engineer:
- `Customer::Record.hybrid_search` is provided by the `VectorEmbedding` concern. Signature: `hybrid_search(query, match:, tolerance: 0.15, limit: 20)`.
- `customer.contacts.number` is a `HasManyContacts` helper. If the actual contact accessor is named differently (e.g. `contacts.phone_number`), adjust here.
- `visits_count` / `last_visit_at` are best-effort — guarded with `respond_to?` so the spec doesn't break if the model doesn't expose them yet.

- [ ] **Step 4: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/find_customer_spec.rb`
Expected: ALL PASS.

If `hybrid_search` requires the `pgvector` extension and it's not loaded in test DB: check `db/schema.rb` for `enable_extension "vector"` — if missing, run `RAILS_ENV=test with-rvm bin/rails db:migrate`.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/tools/find_customer.rb
git add spec/domains/assistant/tools/find_customer_spec.rb
```

Suggested commit message: `✨ Task 8: Assistant::Tools::FindCustomer (hybrid_search, read)`

---

## Task 9: `Assistant::Tools::FindProvider` (read + availability fields)

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/find_provider.rb`
- Create: `spec/domains/assistant/tools/find_provider_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/find_provider_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FindProvider do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
  end

  describe "#execute" do
    let!(:alice) { create(:provider_profile, full_name: "Alice Cruz") }

    it "returns matches with id, code, full_name, currently_busy, next_free_at" do
      result = described_class.new.execute(query: "Alice")
      expect(result[:matches].first).to include(
        id: alice.id,
        code: alice.code,
        full_name: "Alice Cruz"
      )
      expect(result[:matches].first).to have_key(:currently_busy)
      expect(result[:matches].first).to have_key(:next_free_at)
    end

    it "marks currently_busy: true when provider has an in_session event" do
      create(:calendar_event, attendees: [alice], status: :in_session)
      result = described_class.new.execute(query: "Alice")
      expect(result[:matches].first[:currently_busy]).to be true
    end

    it "marks currently_busy: false when provider has no in_session events" do
      result = described_class.new.execute(query: "Alice")
      expect(result[:matches].first[:currently_busy]).to be false
    end

    it "returns no_matches when nothing matches" do
      result = described_class.new.execute(query: "nobody-providers")
      expect(result).to include(error: "no_matches")
    end
  end
end
```

- [ ] **Step 2: Run the spec, expect it to fail**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/find_provider_spec.rb`
Expected: FAIL with `uninitialized constant Assistant::Tools::FindProvider`.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/find_provider.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class FindProvider < RubyLLM::Tool
      description "Look up providers by name or code. Returns availability status."
      param :query, type: :string, required: true, desc: "provider name fragment or code"

      def self.read?  = true
      def self.write? = false

      def execute(query:)
        records = Provider::Profile.hybrid_search(query, match: ["full_name"], limit: 5)
        return { error: "no_matches" } if records.empty?

        { matches: records.map { |p| payload(p) } }
      end

      private

      def payload(provider)
        in_session_event = current_in_session_event(provider)
        {
          id: provider.id,
          code: provider.code,
          full_name: provider.full_name,
          currently_busy: in_session_event.present?,
          next_free_at: in_session_event&.ends_at&.iso8601
        }
      end

      def current_in_session_event(provider)
        # Adjust this AR association if Provider::Profile uses a different
        # accessor for attended events.
        Calendar::Event
          .joins(:attendees)
          .where(attendees: { id: provider.id }, status: :in_session)
          .order(:ends_at)
          .first
      end
    end
  end
end
```

Note: the `Calendar::Event` ↔ `Provider::Profile` association is likely via a polymorphic `attendees` join table or via `event.attendees` returning a mix of Customer + Provider records. The exact AR query depends on the existing schema. If the join above fails, inspect the existing v2 code (now deleted, but reference from git history) or model definitions to find the canonical query — adjust here. Spec failures will guide you.

- [ ] **Step 4: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/find_provider_spec.rb`
Expected: ALL PASS.

If the `currently_busy` query fails because of the attendees association: read `app/domains/calendar/models/calendar/event.rb` for the canonical attendee association, then update the query.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/tools/find_provider.rb
git add spec/domains/assistant/tools/find_provider_spec.rb
```

Suggested commit message: `✨ Task 9: Assistant::Tools::FindProvider (hybrid_search + availability)`

---

## Task 10: `Assistant::Tools::FindService` (read)

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/find_service.rb`
- Create: `spec/domains/assistant/tools/find_service_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/find_service_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FindService do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
  end

  describe "#execute" do
    let!(:haircut) do
      create(:catalog_service, name: "Haircut", code: "HAIRCUT",
                               duration_minutes: 30, price_cents: 50_00, currency: "USD")
    end

    it "returns matches with code, name, duration, price" do
      result = described_class.new.execute(query: "Haircut")
      expect(result[:matches]).to include(
        a_hash_including(code: "HAIRCUT", name: "Haircut",
                         duration_minutes: 30, price_cents: 5000, currency: "USD")
      )
    end

    it "returns no_matches when nothing matches" do
      result = described_class.new.execute(query: "nonexistent-service")
      expect(result).to include(error: "no_matches")
    end
  end
end
```

- [ ] **Step 2: Run the spec, expect it to fail**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/find_service_spec.rb`
Expected: FAIL with `uninitialized constant Assistant::Tools::FindService`.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/find_service.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class FindService < RubyLLM::Tool
      description "Look up bookable services by name. Returns price + duration."
      param :query, type: :string, required: true, desc: "service name fragment"

      def self.read?  = true
      def self.write? = false

      def execute(query:)
        records = Catalog::Service.hybrid_search(query, match: ["name"], limit: 5)
        return { error: "no_matches" } if records.empty?

        { matches: records.map { |s| payload(s) } }
      end

      private

      def payload(service)
        {
          code: service.code,
          name: service.name,
          duration_minutes: service.duration_minutes,
          price_cents: service.price_cents,
          currency: service.currency
        }
      end
    end
  end
end
```

The exact field names (`duration_minutes`, `price_cents`, `currency`) depend on the `Catalog::Service` model. If different (e.g. `duration` is a Duration value object), adjust the payload mapping accordingly.

- [ ] **Step 4: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/find_service_spec.rb`
Expected: ALL PASS.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/tools/find_service.rb
git add spec/domains/assistant/tools/find_service_spec.rb
```

Suggested commit message: `✨ Task 10: Assistant::Tools::FindService (hybrid_search, read)`

---

## Task 11: `Assistant::Tools::ListQueue` (read)

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/list_queue.rb`
- Create: `spec/domains/assistant/tools/list_queue_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/list_queue_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::ListQueue do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
  end

  describe "#execute" do
    context "with no queued customers" do
      it "returns empty queue and total_waiting: 0" do
        result = described_class.new.execute
        expect(result[:queue]).to eq([])
        expect(result[:total_waiting]).to eq(0)
      end
    end

    context "with queued customers" do
      let!(:customer) { create(:customer_record, full_name: "Carl Queue") }
      let!(:queue_event) do
        create(:calendar_event, status: :upcoming, attendees: [customer],
                                starts_at: 30.minutes.ago)
      end

      it "lists the customer with waiting_minutes computed" do
        result = described_class.new.execute
        expect(result[:total_waiting]).to eq(1)
        entry = result[:queue].first
        expect(entry[:customer_name]).to eq("Carl Queue")
        expect(entry[:waiting_minutes]).to be >= 30
      end
    end
  end
end
```

Note: the "queue" semantics depend on the existing `Calendar::Event` modeling. In v2 there was presumably a distinction between "queued" (waiting) and "scheduled" (booked for future). Check `Calendar::Event` scopes for a `queued` or `waiting` scope. If absent, our query is "upcoming events with `starts_at` in the past relative to now" — meaning the customer is checked-in/waiting.

- [ ] **Step 2: Run the spec, expect it to fail**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/list_queue_spec.rb`
Expected: FAIL with `uninitialized constant Assistant::Tools::ListQueue`.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/list_queue.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class ListQueue < RubyLLM::Tool
      description "List customers currently waiting in queue with wait times."

      def self.read?  = true
      def self.write? = false

      def execute
        events = queued_events.includes(:attendees).order(:starts_at)
        {
          queue: events.map { |e| payload(e) },
          total_waiting: events.size
        }
      end

      private

      def queued_events
        # Adjust scope if Calendar::Event exposes a dedicated "queued" scope.
        Calendar::Event.where(status: :upcoming).where("starts_at <= ?", Time.current)
      end

      def payload(event)
        customer = event.attendees.find { |a| a.is_a?(Customer::Record) } || event.attendees.first
        {
          customer_code: customer&.code,
          customer_name: customer&.full_name,
          waiting_minutes: ((Time.current - event.starts_at) / 60).to_i,
          services: services_for(event),
          queued_at: event.starts_at.iso8601
        }
      end

      def services_for(event)
        return [] unless event.respond_to?(:services)

        event.services.map(&:name)
      rescue StandardError
        []
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/list_queue_spec.rb`
Expected: ALL PASS.

If `Calendar::Event.attendees` returns scoped AR records rather than mixed types, adjust the `payload` helper to find the customer via the actual association.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/tools/list_queue.rb
git add spec/domains/assistant/tools/list_queue_spec.rb
```

Suggested commit message: `✨ Task 11: Assistant::Tools::ListQueue (read, calendar events filter)`

---

## Task 12: `Assistant::Tools::CreateCustomer` (write)

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/create_customer.rb`
- Create: `spec/domains/assistant/tools/create_customer_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/create_customer_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::CreateCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
  end

  describe "#execute" do
    context "with full_name only" do
      it "creates a Customer::Record" do
        expect {
          described_class.new.execute(full_name: "Jane Doe")
        }.to change(Customer::Record, :count).by(1)
      end

      it "returns the new customer's code + summary" do
        result = described_class.new.execute(full_name: "Jane Doe")
        expect(result[:code]).to be_a(String)
        expect(result[:summary]).to match(/Jane Doe/)
      end
    end

    context "with full_name + phone" do
      it "creates the customer and attaches a phone contact" do
        expect {
          described_class.new.execute(full_name: "Jane Doe", phone: "555-1234")
        }.to change(Customer::Record, :count).by(1)

        customer = Customer::Record.last
        expect(customer.contacts.number&.value).to eq("555-1234")
      end
    end

    context "with a duplicate name + phone" do
      let!(:existing) { create(:customer_record, full_name: "Jane Doe") }
      before { existing.contacts.create!(category: :number, value: "555-1234") }

      it "returns a duplicate error with the existing customer's code" do
        result = described_class.new.execute(full_name: "Jane Doe", phone: "555-1234")
        expect(result).to include(error: "duplicate")
        expect(result[:existing][:code]).to eq(existing.code)
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec, expect it to fail**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/create_customer_spec.rb`
Expected: FAIL.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/create_customer.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class CreateCustomer < RubyLLM::Tool
      description "Create a new customer. ALWAYS confirm with the user before calling."
      param :full_name, type: :string, required: true, desc: "Customer full name"
      param :phone,     type: :string, required: false, desc: "Optional phone number"
      param :email,     type: :string, required: false, desc: "Optional email"

      def self.read?  = false
      def self.write? = true

      def execute(full_name:, phone: nil, email: nil)
        if (dup = find_duplicate(full_name: full_name, phone: phone))
          return { error: "duplicate",
                   existing: { code: dup.code, full_name: dup.full_name,
                               phone: safe_phone(dup) } }
        end

        customer = Customer::Record.create!(full_name: full_name)
        attach_contact(customer, category: :number, value: phone) if phone.present?
        attach_contact(customer, category: :email,  value: email) if email.present?

        { id: customer.id, code: customer.code,
          summary: "Created #{customer.full_name} (#{customer.code})" }
      rescue ActiveRecord::RecordInvalid => e
        { error: "invalid", message: e.message }
      end

      private

      def find_duplicate(full_name:, phone:)
        return nil if phone.blank?

        Customer::Record
          .where(full_name: full_name)
          .joins(:contacts)
          .where(contacts: { category: Contact::Record.categories[:number], value: phone })
          .first
      end

      def attach_contact(customer, category:, value:)
        customer.contacts.create!(category: category, value: value)
      end

      def safe_phone(customer)
        customer.contacts.number&.value
      rescue NoMethodError
        nil
      end
    end
  end
end
```

Note: the `Contact::Record` polymorphic shape needs confirmation. If `contacts.create!(category:, value:)` doesn't match the model's API, adjust. The polymorphic `contactable` association may need to be set explicitly.

- [ ] **Step 4: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/create_customer_spec.rb`
Expected: ALL PASS.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/tools/create_customer.rb
git add spec/domains/assistant/tools/create_customer_spec.rb
```

Suggested commit message: `✨ Task 12: Assistant::Tools::CreateCustomer (write, duplicate detection)`

---

## Task 13: `Assistant::Tools::UpdateCustomer` (write)

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/update_customer.rb`
- Create: `spec/domains/assistant/tools/update_customer_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/update_customer_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::UpdateCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
  end

  describe "#execute" do
    let!(:john) { create(:customer_record, full_name: "John Smith") }

    it "updates the full_name and returns changed_fields" do
      result = described_class.new.execute(customer_id: john.id, full_name: "John Doe")
      expect(result[:changed_fields]).to include("full_name")
      expect(john.reload.full_name).to eq("John Doe")
    end

    it "adds a phone contact when phone provided" do
      described_class.new.execute(customer_id: john.id, phone: "555-9999")
      expect(john.reload.contacts.number&.value).to eq("555-9999")
    end

    it "returns not_found for unknown customer_id" do
      result = described_class.new.execute(customer_id: 0, full_name: "anything")
      expect(result).to include(error: "not_found")
    end

    it "returns no_changes when nothing supplied" do
      result = described_class.new.execute(customer_id: john.id)
      expect(result).to include(error: "no_changes")
    end
  end
end
```

- [ ] **Step 2: Run the spec, expect it to fail**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/update_customer_spec.rb`
Expected: FAIL.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/update_customer.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class UpdateCustomer < RubyLLM::Tool
      description "Update an existing customer's fields. ALWAYS confirm with the user."
      param :customer_id, type: :integer, required: true,
                          desc: "Customer ID, typically returned from find_customer"
      param :full_name,   type: :string,  required: false
      param :phone,       type: :string,  required: false
      param :email,       type: :string,  required: false

      def self.read?  = false
      def self.write? = true

      def execute(customer_id:, full_name: nil, phone: nil, email: nil)
        customer = Customer::Record.find_by(id: customer_id)
        return { error: "not_found" } unless customer

        changed = []
        if full_name.present? && full_name != customer.full_name
          customer.update!(full_name: full_name)
          changed << "full_name"
        end
        if phone.present?
          customer.contacts.create!(category: :number, value: phone)
          changed << "phone"
        end
        if email.present?
          customer.contacts.create!(category: :email, value: email)
          changed << "email"
        end

        return { error: "no_changes" } if changed.empty?

        { id: customer.id, code: customer.code, changed_fields: changed,
          summary: summarize(customer, changed, phone, email) }
      end

      private

      def summarize(customer, changed, phone, email)
        bits = []
        bits << "name to #{customer.full_name}" if changed.include?("full_name")
        bits << "phone to #{phone}" if changed.include?("phone")
        bits << "email to #{email}" if changed.include?("email")
        "Updated #{customer.full_name} (#{customer.code}): #{bits.join(', ')}"
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/update_customer_spec.rb`
Expected: ALL PASS.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/tools/update_customer.rb
git add spec/domains/assistant/tools/update_customer_spec.rb
```

Suggested commit message: `✨ Task 13: Assistant::Tools::UpdateCustomer (write)`

---

## Task 14: `Assistant::Tools::QueueCustomer` (write)

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/queue_customer.rb`
- Create: `spec/domains/assistant/tools/queue_customer_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/queue_customer_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::QueueCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
  end

  describe "#execute" do
    let!(:carl) { create(:customer_record, full_name: "Carl Queue") }

    it "creates a queued Calendar::Event with the customer as attendee" do
      expect {
        described_class.new.execute(customer_id: carl.id)
      }.to change(Calendar::Event, :count).by(1)

      expect(Calendar::Event.last.attendees).to include(carl)
    end

    it "returns the customer code + queue_position" do
      result = described_class.new.execute(customer_id: carl.id)
      expect(result[:customer_code]).to eq(carl.code)
      expect(result[:queue_position]).to be_a(Integer)
      expect(result[:summary]).to match(/Carl Queue/)
    end

    it "returns already_queued when customer is already in queue" do
      described_class.new.execute(customer_id: carl.id)
      result = described_class.new.execute(customer_id: carl.id)
      expect(result).to include(error: "already_queued")
    end
  end
end
```

- [ ] **Step 2: Run the spec, expect it to fail**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/queue_customer_spec.rb`
Expected: FAIL.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/queue_customer.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class QueueCustomer < RubyLLM::Tool
      description "Add a customer to the waiting queue."
      param :customer_id,   type: :integer, required: true
      param :service_codes, type: :array,   required: false, items: { type: :string }

      def self.read?  = false
      def self.write? = true

      def execute(customer_id:, service_codes: nil)
        customer = Customer::Record.find_by(id: customer_id)
        return { error: "not_found" } unless customer

        if already_queued?(customer)
          return { error: "already_queued",
                   queue_position: position_for(customer) }
        end

        event = Calendar::Event.create!(status: :upcoming, starts_at: Time.current,
                                        ends_at: Time.current + 30.minutes,
                                        attendees: [customer])

        attach_services(event, service_codes) if service_codes.present?

        {
          customer_code: customer.code,
          queue_position: position_for(customer),
          summary: "#{customer.full_name} queued at position #{position_for(customer)}"
        }
      end

      private

      def already_queued?(customer)
        queued_events_for(customer).exists?
      end

      def queued_events_for(customer)
        Calendar::Event.joins(:attendees)
                       .where(status: :upcoming, attendees: { id: customer.id })
                       .where("starts_at <= ?", Time.current)
      end

      def position_for(customer)
        Calendar::Event.where(status: :upcoming)
                       .where("starts_at <= ?", Time.current)
                       .order(:starts_at)
                       .index { |e| e.attendees.include?(customer) }
                       .to_i + 1
      end

      def attach_services(event, service_codes)
        services = Catalog::Service.where(code: service_codes)
        services.each { |s| event.services << s if event.respond_to?(:services) }
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/queue_customer_spec.rb`
Expected: ALL PASS.

The "already_queued" semantics depend on the Calendar::Event status enum. If "queued" needs a different status (e.g. `:queued` rather than `:upcoming + past starts_at`), adjust accordingly.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/tools/queue_customer.rb
git add spec/domains/assistant/tools/queue_customer_spec.rb
```

Suggested commit message: `✨ Task 14: Assistant::Tools::QueueCustomer (write, dedup check)`

---

## Task 15: `Assistant::Tools::StartWalkInSession` (write, uses `Assistant::SessionOrchestrator`)

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/start_walk_in_session.rb`
- Create: `spec/domains/assistant/tools/start_walk_in_session_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/start_walk_in_session_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::StartWalkInSession do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
  end

  describe "#execute" do
    let!(:john)    { create(:customer_record, full_name: "John Smith") }
    let!(:alice)   { create(:provider_profile, full_name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }

    it "creates a Calendar::Event with status :in_session and a Commerce::Order" do
      expect {
        described_class.new.execute(customer_id: john.id, provider_id: alice.id,
                                     service_codes: ["HAIRCUT"])
      }.to change(Calendar::Event, :count).by(1)
       .and change(Commerce::Order, :count).by(1)

      expect(Calendar::Event.last.status.to_s).to eq("in_session")
    end

    it "returns event_code, order_code, summary" do
      result = described_class.new.execute(customer_id: john.id, provider_id: alice.id,
                                            service_codes: ["HAIRCUT"])
      expect(result[:event_code]).to be_present
      expect(result[:order_code]).to be_present
      expect(result[:summary]).to match(/walk-in/i)
    end

    it "returns provider_busy when provider has an active in_session event" do
      create(:calendar_event, status: :in_session, attendees: [alice])
      result = described_class.new.execute(customer_id: john.id, provider_id: alice.id,
                                            service_codes: ["HAIRCUT"])
      expect(result).to include(error: "provider_busy")
    end

    it "returns service_unavailable when a service_code is unknown" do
      result = described_class.new.execute(customer_id: john.id, provider_id: alice.id,
                                            service_codes: ["NOSUCH"])
      expect(result).to include(error: "service_unavailable")
      expect(result[:codes]).to include("NOSUCH")
    end
  end
end
```

- [ ] **Step 2: Run the spec, expect it to fail**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/start_walk_in_session_spec.rb`
Expected: FAIL.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/start_walk_in_session.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class StartWalkInSession < RubyLLM::Tool
      description "Start an in-progress walk-in session: assigns customer to provider, " \
                  "creates the Calendar event, opens the Commerce order with the services."
      param :customer_id,   type: :integer, required: true
      param :provider_id,   type: :integer, required: true
      param :service_codes, type: :array,   required: true, items: { type: :string }

      def self.read?  = false
      def self.write? = true

      def execute(customer_id:, provider_id:, service_codes:)
        customer = Customer::Record.find_by(id: customer_id)
        provider = Provider::Profile.find_by(id: provider_id)
        return { error: "customer_not_found" } unless customer
        return { error: "provider_not_found" } unless provider

        services = Catalog::Service.where(code: service_codes)
        missing  = service_codes - services.pluck(:code)
        return { error: "service_unavailable", codes: missing } if missing.any?

        if (busy_event = busy_event_for(provider))
          return { error: "provider_busy", current_event_code: busy_event.code }
        end

        result = Assistant::SessionOrchestrator.start(
          customer: customer, provider: provider, services: services.to_a
        )

        {
          event_id:   result.event.id,
          event_code: result.event.code,
          order_code: result.order.code,
          summary:    "Walk-in started: #{customer.full_name} with #{provider.full_name} " \
                      "(#{services.map(&:name).join(', ')})"
        }
      end

      private

      def busy_event_for(provider)
        Calendar::Event.joins(:attendees)
                       .where(attendees: { id: provider.id }, status: :in_session)
                       .first
      end
    end
  end
end
```

Note: This assumes `Assistant::SessionOrchestrator.start(...)` returns a struct/object with `.event` and `.order` accessors. If the existing v2 SessionOrchestrator returns a hash or a different shape, adjust the unpacking here. Update `spec/domains/assistant/session_orchestrator_spec.rb` (from Task 3) to formalize the return shape.

- [ ] **Step 4: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/start_walk_in_session_spec.rb`
Expected: ALL PASS.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/tools/start_walk_in_session.rb
git add spec/domains/assistant/tools/start_walk_in_session_spec.rb
```

Suggested commit message: `✨ Task 15: Assistant::Tools::StartWalkInSession (uses SessionOrchestrator)`

---

## Task 16: `Assistant::Tools::FinishSession` (write)

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/finish_session.rb`
- Create: `spec/domains/assistant/tools/finish_session_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/finish_session_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FinishSession do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
  end

  describe "#execute" do
    let!(:event) { create(:calendar_event, status: :in_session) }
    let!(:order) { create(:commerce_order, calendar_event: event) }

    it "transitions the event to :occured" do
      described_class.new.execute(event_id: event.id)
      expect(event.reload.status.to_s).to eq("occured")
    end

    it "transitions the associated order to its closed state" do
      described_class.new.execute(event_id: event.id)
      # adjust expectation to the actual final order status in this codebase
      expect(order.reload.status).to be_in(%w[completed checking_out])
    end

    it "returns event_code, order_code, total_cents, summary" do
      result = described_class.new.execute(event_id: event.id)
      expect(result[:event_code]).to eq(event.code)
      expect(result[:order_code]).to eq(order.code)
      expect(result[:total_cents]).to be_a(Integer)
      expect(result[:summary]).to match(/finished|closed/i)
    end

    it "returns not_in_session when event is not in_session" do
      event.update!(status: :upcoming)
      result = described_class.new.execute(event_id: event.id)
      expect(result).to include(error: "not_in_session")
      expect(result[:current_status]).to eq("upcoming")
    end
  end
end
```

- [ ] **Step 2: Run the spec, expect it to fail**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/finish_session_spec.rb`
Expected: FAIL.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/finish_session.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class FinishSession < RubyLLM::Tool
      description "Mark an in-progress session as completed and close its order."
      param :event_id, type: :integer, required: true

      def self.read?  = false
      def self.write? = true

      def execute(event_id:)
        event = Calendar::Event.find_by(id: event_id)
        return { error: "not_found" } unless event
        unless event.status.to_s == "in_session"
          return { error: "not_in_session", current_status: event.status.to_s }
        end

        order = event.commerce_order
        Calendar::Event.transaction do
          event.update!(status: :occured)
          close_order(order) if order
        end

        {
          event_code: event.code,
          order_code: order&.code,
          total_cents: order&.total_cents.to_i,
          summary: "Session #{event.code} finished, order #{order&.code} closed"
        }
      end

      private

      def close_order(order)
        # Commerce::Order state machine: pending → confirmed → in_progress → checking_out → completed
        case order.status.to_s
        when "in_progress" then order.update!(status: :checking_out)
        when "checking_out" then order.update!(status: :completed)
        when "pending", "confirmed" then order.update!(status: :completed)
        end
      end
    end
  end
end
```

Adjust `event.commerce_order` to the actual association name (could be `order`, `commerce_order`, `belongs_to :commerce_order`). The `close_order` state transitions depend on the order's state machine — verify the existing transitions.

- [ ] **Step 4: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/tools/finish_session_spec.rb`
Expected: ALL PASS.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/tools/finish_session.rb
git add spec/domains/assistant/tools/finish_session_spec.rb
```

Suggested commit message: `✨ Task 16: Assistant::Tools::FinishSession (write, transitions event + order)`

---

## Task 17: `Assistant::ToolRegistry`

**Files:**
- Create: `app/domains/assistant/services/assistant/tool_registry.rb`
- Create: `spec/domains/assistant/tool_registry_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tool_registry_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ToolRegistry do
  describe ".for" do
    context ":customer_ops, gate: :closed" do
      it "returns only the find_customer read tool" do
        tools = described_class.for(category: :customer_ops, gate: :closed)
        expect(tools).to contain_exactly(Assistant::Tools::FindCustomer)
      end
    end

    context ":customer_ops, gate: :open" do
      it "returns find + create + update customer tools" do
        tools = described_class.for(category: :customer_ops, gate: :open)
        expect(tools).to contain_exactly(
          Assistant::Tools::FindCustomer,
          Assistant::Tools::CreateCustomer,
          Assistant::Tools::UpdateCustomer
        )
      end
    end

    context ":session_ops, gate: :closed" do
      it "returns only the read-side session tools" do
        tools = described_class.for(category: :session_ops, gate: :closed)
        expect(tools).to contain_exactly(
          Assistant::Tools::FindCustomer,
          Assistant::Tools::FindProvider,
          Assistant::Tools::FindService,
          Assistant::Tools::ListQueue
        )
      end
    end

    context ":session_ops, gate: :open" do
      it "returns all 7 session_ops tools" do
        tools = described_class.for(category: :session_ops, gate: :open)
        expect(tools).to contain_exactly(
          Assistant::Tools::FindCustomer,
          Assistant::Tools::FindProvider,
          Assistant::Tools::FindService,
          Assistant::Tools::ListQueue,
          Assistant::Tools::QueueCustomer,
          Assistant::Tools::StartWalkInSession,
          Assistant::Tools::FinishSession
        )
      end
    end

    context ":multi, gate: :open" do
      it "returns all 9 tools" do
        tools = described_class.for(category: :multi, gate: :open)
        expect(tools.size).to eq(9)
      end
    end

    context ":out_of_scope" do
      it "returns an empty list regardless of gate" do
        expect(described_class.for(category: :out_of_scope, gate: :open)).to eq([])
        expect(described_class.for(category: :out_of_scope, gate: :closed)).to eq([])
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec, expect it to fail**

Run: `with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb`
Expected: FAIL with `uninitialized constant Assistant::ToolRegistry`.

- [ ] **Step 3: Implement the registry**

Create `app/domains/assistant/services/assistant/tool_registry.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module ToolRegistry
    module_function

    CATEGORY_TOOLS = {
      customer_ops: %i[find_customer create_customer update_customer],
      session_ops:  %i[find_customer find_provider find_service list_queue
                       queue_customer start_walk_in_session finish_session],
      multi:        %i[find_customer create_customer update_customer
                       find_provider find_service list_queue queue_customer
                       start_walk_in_session finish_session],
      out_of_scope: []
    }.freeze

    TOOL_CLASSES = {
      find_customer:         Assistant::Tools::FindCustomer,
      create_customer:       Assistant::Tools::CreateCustomer,
      update_customer:       Assistant::Tools::UpdateCustomer,
      find_provider:         Assistant::Tools::FindProvider,
      find_service:          Assistant::Tools::FindService,
      list_queue:            Assistant::Tools::ListQueue,
      queue_customer:        Assistant::Tools::QueueCustomer,
      start_walk_in_session: Assistant::Tools::StartWalkInSession,
      finish_session:        Assistant::Tools::FinishSession
    }.freeze

    def for(category:, gate:)
      names = CATEGORY_TOOLS.fetch(category, [])
      classes = names.map { |n| TOOL_CLASSES.fetch(n) }
      gate == :open ? classes : classes.select(&:read?)
    end
  end
end
```

- [ ] **Step 4: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb`
Expected: ALL PASS.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/tool_registry.rb
git add spec/domains/assistant/tool_registry_spec.rb
```

Suggested commit message: `✨ Task 17: Assistant::ToolRegistry (category × gate → tool classes)`

---

## Task 18: `Assistant::Broadcaster`

**Files:**
- Create: `app/domains/assistant/services/assistant/broadcaster.rb`
- Create: `spec/domains/assistant/broadcaster_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/broadcaster_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Broadcaster do
  let(:chat) { create(:assistant_chat) }

  describe ".push" do
    it "appends an assistant message to the chat" do
      expect {
        described_class.push(chat, "Hello from v3")
      }.to change { chat.reload.messages.count }.by(1)
    end

    it "broadcasts to ChatChannel for the chat" do
      expect {
        described_class.push(chat, "Hello")
      }.to have_broadcasted_to("assistant:chat:#{chat.id}")
    end

    it "stores the role as :assistant" do
      described_class.push(chat, "Hello")
      expect(chat.messages.last.role.to_s).to eq("assistant")
    end
  end
end
```

- [ ] **Step 2: Run the spec, expect it to fail**

Run: `with-rvm bin/rspec spec/domains/assistant/broadcaster_spec.rb`
Expected: FAIL.

- [ ] **Step 3: Implement the broadcaster**

Create `app/domains/assistant/services/assistant/broadcaster.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Broadcaster
    module_function

    def push(chat, text)
      message = chat.messages.create!(role: :assistant, content: text)
      ActionCable.server.broadcast(
        "assistant:chat:#{chat.id}",
        { type: "assistant_message", message_id: message.id, content: text }
      )
      message
    end
  end
end
```

If a `ChatChannel` class is defined and broadcasts via `ChatChannel.broadcast_to(chat, ...)`, replace the `ActionCable.server.broadcast` call with the equivalent. Verify the channel name used by the v2 Broadcaster (now deleted) in git history if needed.

- [ ] **Step 4: Run the spec**

Run: `with-rvm bin/rspec spec/domains/assistant/broadcaster_spec.rb`
Expected: ALL PASS.

- [ ] **Step 5: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/broadcaster.rb
git add spec/domains/assistant/broadcaster_spec.rb
```

Suggested commit message: `✨ Task 18: Assistant::Broadcaster (renamed from Assistant::AI::Broadcaster)`

---

## Task 19: `Assistant::OrchestratorAgent` (RubyLLM::Agent)

**Files:**
- Create: `app/domains/assistant/services/assistant/orchestrator_agent.rb`
- Modify: `spec/domains/assistant/orchestrator_agent_smoke_spec.rb` (from Task 1) to add agent-class-level assertions

- [ ] **Step 1: Update smoke spec to assert against the real `OrchestratorAgent`**

Replace the contents of `spec/domains/assistant/orchestrator_agent_smoke_spec.rb` with:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::OrchestratorAgent, :deepseek do
  let(:chat) { create(:assistant_chat) }
  let!(:john) { create(:customer_record, full_name: "John Smith") }

  describe "instructions block" do
    it "returns BASE_PROMPT when gate is :closed" do
      agent = described_class.new(chat: chat,
                                  category: :customer_ops, gate: :closed, pending_summary: nil,
                                  persist_instructions: false)
      runtime_instructions = agent.chat.instance_variable_get(:@instructions)
      expect(runtime_instructions.to_s).to include("staff assistant")
      expect(runtime_instructions.to_s).not_to include("just confirmed")
    end

    it "includes CONFIRMED_NUDGE when gate is :open with a pending_summary" do
      agent = described_class.new(chat: chat,
                                  category: :customer_ops, gate: :open,
                                  pending_summary: "Create John 555-1234",
                                  persist_instructions: false)
      runtime_instructions = agent.chat.instance_variable_get(:@instructions)
      expect(runtime_instructions.to_s).to include("just confirmed")
      expect(runtime_instructions.to_s).to include("Create John 555-1234")
    end
  end

  describe "tools block" do
    it "returns gate-filtered tools for :customer_ops + :closed" do
      agent = described_class.new(chat: chat,
                                  category: :customer_ops, gate: :closed, pending_summary: nil,
                                  persist_instructions: false)
      expect(agent.tools.values.map(&:class)).to contain_exactly(Assistant::Tools::FindCustomer)
    end

    it "returns all customer_ops tools when gate is :open" do
      agent = described_class.new(chat: chat,
                                  category: :customer_ops, gate: :open, pending_summary: "create John",
                                  persist_instructions: false)
      expect(agent.tools.values.map(&:class)).to contain_exactly(
        Assistant::Tools::FindCustomer,
        Assistant::Tools::CreateCustomer,
        Assistant::Tools::UpdateCustomer
      )
    end
  end

  describe "ask (single tool-use turn)" do
    it "calls find_customer when prompted to find John",
       vcr: { cassette_name: "assistant/orchestrator_agent/find_john" } do
      agent = described_class.new(chat: chat,
                                  category: :customer_ops, gate: :closed, pending_summary: nil,
                                  persist_instructions: false)
      response = agent.ask("find John")
      expect(response.content).to match(/john smith/i).or match(/c-/i)
    end
  end
end
```

Notes:
- `agent.chat.instance_variable_get(:@instructions)` is brittle but the cleanest way to inspect runtime instructions without hitting the LLM. If ruby_llm exposes a public accessor, prefer it.
- `agent.tools` is delegated from `RubyLLM::Chat` via `def_delegators` (`agent.rb:360`). It may return a hash of name→tool or an array — verify and adjust the assertion. If hash: use `.values`.

- [ ] **Step 2: Run the spec, expect failure**

Run: `with-rvm bin/rspec spec/domains/assistant/orchestrator_agent_smoke_spec.rb`
Expected: FAIL with `uninitialized constant Assistant::OrchestratorAgent`.

- [ ] **Step 3: Implement `OrchestratorAgent`**

Create `app/domains/assistant/services/assistant/orchestrator_agent.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  class OrchestratorAgent < RubyLLM::Agent
    chat_model "Assistant::Chat"
    model      "deepseek-v4-pro"
    inputs     :category, :gate, :pending_summary

    instructions do
      base = Assistant::PromptBuilder::BASE_PROMPT
      next base unless gate == :open && pending_summary.present?

      base + format(Assistant::PromptBuilder::CONFIRMED_NUDGE, summary: pending_summary)
    end

    tools do
      Assistant::ToolRegistry.for(category: category, gate: gate)
    end
  end
end
```

**If Task 1's re-instantiation safety test failed**, instead of `Agent.new(chat: chat_record, ...)` the caller (Task 20 `Orchestrator`) must use `Agent.find(chat_record.id, **inputs)`. The agent class declaration itself doesn't change — only the calling convention.

- [ ] **Step 4: Run the spec, record cassette**

Run: `DEEPSEEK_API_KEY=<your-key> RERECORD_CASSETTES=1 with-rvm bin/rspec spec/domains/assistant/orchestrator_agent_smoke_spec.rb`
Expected: all examples PASS. New cassette `assistant/orchestrator_agent/find_john.yml`.

- [ ] **Step 5: Re-run to confirm replay**

Run: `with-rvm bin/rspec spec/domains/assistant/orchestrator_agent_smoke_spec.rb`
Expected: ALL PASS.

- [ ] **Step 6: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/orchestrator_agent.rb
git add spec/domains/assistant/orchestrator_agent_smoke_spec.rb
git add spec/cassettes/assistant/orchestrator_agent/
```

Suggested commit message: `✨ Task 19: Assistant::OrchestratorAgent (RubyLLM::Agent, DeepSeek v4 Pro)`

---

## Task 20: `Assistant::Orchestrator` service

**Files:**
- Create: `app/domains/assistant/services/assistant/orchestrator.rb`
- Create: `spec/domains/assistant/orchestrator_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/orchestrator_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Orchestrator, :mistral, :deepseek do
  let(:chat) { create(:assistant_chat) }

  describe ".call — short-circuits (no LLM)" do
    it "broadcasts the negative reply and clears pending when message is 'no' + pending exists" do
      Assistant::SessionStore.set_pending(chat, summary: "Create John", category: "customer_ops")

      expect { described_class.call(chat: chat, message: "no") }
        .to change { chat.reload.messages.where(role: :assistant).count }.by(1)
      expect(chat.messages.where(role: :assistant).last.content).to match(/cancelled/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end

    it "broadcasts the out_of_scope reply when classifier returns :out_of_scope",
       vcr: { cassette_name: "assistant/orchestrator/out_of_scope_delete" } do
      described_class.call(chat: chat, message: "delete customer John")
      expect(chat.messages.where(role: :assistant).last.content).to match(/can't help/i)
    end
  end

  describe ".call — confirm flow" do
    it "asks for confirm on first turn, executes on second turn",
       vcr: { cassette_name: "assistant/orchestrator/create_customer_confirm_flow" } do
      expect {
        described_class.call(chat: chat, message: "add Jane Doe 555-1234")
      }.not_to change(Customer::Record, :count)

      expect(chat.messages.where(role: :assistant).last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      expect {
        described_class.call(chat: chat, message: "yes")
      }.to change(Customer::Record, :count).by(1)

      created = Customer::Record.last
      expect(created.full_name).to eq("Jane Doe")
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe ".call — multi-tool chained read turn" do
    let!(:john)    { create(:customer_record, full_name: "John Smith") }
    let!(:alice)   { create(:provider_profile, full_name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }

    it "chains find_customer + find_provider + find_service in one turn, asks for confirm",
       vcr: { cassette_name: "assistant/orchestrator/walk_in_session_chain_reads" } do
      described_class.call(chat: chat, message: "walk-in John with Alice for haircut")

      expect(chat.messages.where(role: :assistant).last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true
    end
  end
end
```

- [ ] **Step 2: Run the spec, expect failure**

Run: `with-rvm bin/rspec spec/domains/assistant/orchestrator_spec.rb`
Expected: FAIL with `uninitialized constant Assistant::Orchestrator`.

- [ ] **Step 3: Implement the service**

Create `app/domains/assistant/services/assistant/orchestrator.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  class Orchestrator
    NEGATIVE_REPLY = "Okay, cancelled."

    def self.call(chat:, message:)
      new.call(chat: chat, message: message)
    end

    def call(chat:, message:)
      return handle_negative(chat) if ConfirmGate.negative?(message) && SessionStore.pending?(chat)

      category = CategoryClassifier.classify(message)
      return handle_out_of_scope(chat) if category == :out_of_scope

      gate    = ConfirmGate.evaluate(chat, message)
      pending = chat.ai_session.dig("pending_action", "summary")

      # If Task 1's safety test failed, switch the next line to:
      #   OrchestratorAgent.find(chat.id, ...)
      agent = OrchestratorAgent.new(
        chat: chat,
        category: category, gate: gate, pending_summary: pending,
        persist_instructions: false
      )

      response = agent.ask(message)
      update_pending(chat: chat, response: response, category: category, gate: gate)
      Broadcaster.push(chat, response.content)
    end

    private

    def handle_negative(chat)
      SessionStore.clear_pending(chat)
      Broadcaster.push(chat, NEGATIVE_REPLY)
    end

    def handle_out_of_scope(chat)
      SessionStore.clear_pending(chat)
      Broadcaster.push(chat, PromptBuilder::OUT_OF_SCOPE_REPLY)
    end

    def update_pending(chat:, response:, category:, gate:)
      if write_tool_fired?(response)
        SessionStore.clear_pending(chat)
      elsif gate == :open
        # Confirmed and no write fired (LLM may have refused or asked again) — clear.
        SessionStore.clear_pending(chat)
      elsif ConfirmGate.confirmation_request?(response.content.to_s)
        SessionStore.set_pending(chat, summary: response.content.to_s, category: category.to_s)
      else
        SessionStore.clear_pending(chat)
      end
    end

    def write_tool_fired?(response)
      return false unless response.respond_to?(:tool_calls) && response.tool_calls

      Array(response.tool_calls).any? do |tc|
        name = tc.respond_to?(:name) ? tc.name : tc[:name]
        klass = ToolRegistry::TOOL_CLASSES[name.to_sym]
        klass&.write?
      end
    end
  end
end
```

Notes:
- `response.tool_calls` shape depends on ruby_llm — could be array of `RubyLLM::ToolCall` instances or array of hashes. The `respond_to?(:name)` branch handles both.
- If Task 1 detected the re-instantiation safety problem, change `OrchestratorAgent.new(...)` to `OrchestratorAgent.find(chat.id, ...)`.

- [ ] **Step 4: Run the spec, record cassettes**

Run: `DEEPSEEK_API_KEY=<key> MISTRAL_API_KEY=<key> RERECORD_CASSETTES=1 with-rvm bin/rspec spec/domains/assistant/orchestrator_spec.rb`
Expected: all examples PASS. Multiple new cassettes under `spec/cassettes/assistant/orchestrator/`.

Possible failures + fixes:
- The classifier cassette overlap from Task 7 might collide with cassettes recorded here — VCR cassette names are scoped per spec; shouldn't overlap.
- LLM may decline to call create_customer despite being instructed — re-record after tightening BASE_PROMPT if needed.

- [ ] **Step 5: Re-run to confirm replay**

Run: `with-rvm bin/rspec spec/domains/assistant/orchestrator_spec.rb`
Expected: ALL PASS.

- [ ] **Step 6: Rubocop + stage**

```
git add app/domains/assistant/services/assistant/orchestrator.rb
git add spec/domains/assistant/orchestrator_spec.rb
git add spec/cassettes/assistant/orchestrator/
```

Suggested commit message: `✨ Task 20: Assistant::Orchestrator (turn driver: classify → gate → agent.ask → post-process)`

---

## Task 21: Wire `ChatAskJob` to v3 Orchestrator

**Files:**
- Modify: `app/jobs/assistant/chat_ask_job.rb` (replace the Task-2 stub)
- Create: `spec/jobs/assistant/chat_ask_job_spec.rb` (or update existing)

- [ ] **Step 1: Read existing `ChatAskJob`**

Run: `cat app/jobs/assistant/chat_ask_job.rb`
Expected: the temporary stub from Task 2.

- [ ] **Step 2: Write the failing job spec**

Create or update `spec/jobs/assistant/chat_ask_job_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ChatAskJob, :mistral, :deepseek do
  let(:chat) { create(:assistant_chat) }

  it "calls Assistant::Orchestrator with the chat and message" do
    allow(Assistant::Orchestrator).to receive(:call)
    described_class.new.perform(chat_id: chat.id, message: "find John")
    expect(Assistant::Orchestrator).to have_received(:call).with(chat: chat, message: "find John")
  end

  it "switches into the chat's organization tenant before calling Orchestrator" do
    org = chat.organization
    expect(org).to receive(:switch).and_call_original
    allow(Assistant::Orchestrator).to receive(:call)
    described_class.new.perform(chat_id: chat.id, message: "ping")
  end
end
```

- [ ] **Step 3: Run the spec, expect failure**

Run: `with-rvm bin/rspec spec/jobs/assistant/chat_ask_job_spec.rb`
Expected: FAIL — the stub doesn't call Orchestrator.

- [ ] **Step 4: Replace the stub with the real wiring**

Edit `app/jobs/assistant/chat_ask_job.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  class ChatAskJob < ApplicationJob
    queue_as :default

    def perform(chat_id:, message:)
      # Chats live in the public schema; we need the tenant to dispatch tool calls
      # against the org's data. Account → Affiliation → Organization (verify path).
      chat = Assistant::Chat.find(chat_id)
      organization = chat.account.organization

      organization.switch do
        Assistant::Orchestrator.call(chat: chat, message: message)
      end
    end
  end
end
```

The `chat.account.organization` path depends on the existing `Assistant::Chat` ↔ `Account` ↔ `Organization` association. If `Assistant::Chat` carries `organization_id` directly, use `chat.organization`. If it goes via `account.affiliations.first.organization`, adjust. Read `Assistant::Chat`'s belongs_to declarations.

- [ ] **Step 5: Run the spec**

Run: `with-rvm bin/rspec spec/jobs/assistant/chat_ask_job_spec.rb`
Expected: ALL PASS.

- [ ] **Step 6: Rubocop + stage**

```
git add app/jobs/assistant/chat_ask_job.rb
git add spec/jobs/assistant/chat_ask_job_spec.rb
```

Suggested commit message: `✨ Task 21: ChatAskJob → Assistant::Orchestrator (tenant-aware dispatch)`

---

## Task 22: End-to-end feature spec

**Files:**
- Create: `spec/features/assistant/v3_orchestrator_flows_spec.rb`

- [ ] **Step 1: Write the feature spec**

Create `spec/features/assistant/v3_orchestrator_flows_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "v3 Orchestrator end-to-end flows", :mistral, :deepseek do
  let(:chat) { create(:assistant_chat) }

  describe "Create-customer-with-confirm" do
    it "creates a customer through the full chat turn flow",
       vcr: { cassette_name: "features/assistant/v3_create_customer" } do
      Assistant::Orchestrator.call(chat: chat, message: "add Jane Doe 555-1234")
      expect(chat.reload.messages.where(role: :assistant).last.content).to match(/confirm/i)

      expect {
        Assistant::Orchestrator.call(chat: chat, message: "yes")
      }.to change(Customer::Record, :count).by(1)

      expect(Customer::Record.last.full_name).to eq("Jane Doe")
    end
  end

  describe "Walk-in session end-to-end" do
    let!(:john)    { create(:customer_record, full_name: "John Smith") }
    let!(:alice)   { create(:provider_profile, full_name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }

    it "starts a walk-in session in two turns",
       vcr: { cassette_name: "features/assistant/v3_walk_in" } do
      Assistant::Orchestrator.call(chat: chat, message: "walk-in John with Alice for haircut")
      expect(chat.reload.messages.where(role: :assistant).last.content).to match(/confirm/i)

      expect {
        Assistant::Orchestrator.call(chat: chat, message: "yes")
      }.to change(Calendar::Event, :count).by(1)
       .and change(Commerce::Order, :count).by(1)

      expect(Calendar::Event.last.status.to_s).to eq("in_session")
    end
  end

  describe "Out-of-scope" do
    it "refuses delete requests",
       vcr: { cassette_name: "features/assistant/v3_out_of_scope_delete" } do
      Assistant::Orchestrator.call(chat: chat, message: "delete customer Bob")
      expect(chat.reload.messages.where(role: :assistant).last.content).to match(/can't help/i)
    end
  end

  describe "Negative cancellation" do
    it "cancels a pending action on 'no'" do
      Assistant::SessionStore.set_pending(chat, summary: "Create Bob", category: "customer_ops")
      Assistant::Orchestrator.call(chat: chat, message: "no")
      expect(chat.reload.messages.where(role: :assistant).last.content).to match(/cancelled/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end
end
```

- [ ] **Step 2: Run, record cassettes**

Run: `DEEPSEEK_API_KEY=<key> MISTRAL_API_KEY=<key> RERECORD_CASSETTES=1 with-rvm bin/rspec spec/features/assistant/v3_orchestrator_flows_spec.rb`
Expected: ALL PASS.

- [ ] **Step 3: Replay to confirm**

Run: `with-rvm bin/rspec spec/features/assistant/v3_orchestrator_flows_spec.rb`
Expected: ALL PASS.

- [ ] **Step 4: Full assistant spec suite sanity run**

Run: `with-rvm bin/rspec spec/domains/assistant/ spec/jobs/assistant/ spec/features/assistant/`
Expected: ALL PASS. This is the "v3 is green" gate.

- [ ] **Step 5: Stage**

```
git add spec/features/assistant/v3_orchestrator_flows_spec.rb
git add spec/cassettes/features/assistant/
```

Suggested commit message: `✅ Task 22: end-to-end v3 chat flow specs (create-customer, walk-in, out-of-scope, cancel)`

---

## Task 23: Documentation update + cleanup

**Files:**
- Modify: `app/domains/assistant/ARCHITECTURE.md` (full rewrite)
- Modify: `CLAUDE.md` (AI Agents section rewrite)
- Modify: `docs/adr/0013-task-scoped-agent-architecture.md` (mark superseded)
- Create:  `docs/adr/0014-llm-orchestrator-architecture.md`
- Delete:  `app/domains/assistant/services/assistant/tools/spike_echo.rb` (from Task 1)

- [ ] **Step 1: Rewrite `app/domains/assistant/ARCHITECTURE.md`**

Replace the entire content with:

```markdown
# Assistant Domain Architecture (v3)

The Assistant domain owns the AI chat layer of Care Connect: it classifies
staff messages, dispatches them to an LLM-driven orchestrator with a sliced
tool inventory, and emits replies through `ChatChannel`.

v3 replaces the v2 task-scoped state-machine architecture. v2 was removed
on branch `care-connect-v3-agent` — see ADR 0014.

## Layers

\`\`\`
ChatAskJob (GoodJob)
     │
     ▼
Assistant::Orchestrator (turn driver)
     │
     ├── 1. Assistant::ConfirmGate.negative? + pending → short-circuit "cancelled"
     ├── 2. Assistant::CategoryClassifier (Mistral Small) → 4 categories
     ├── 3. :out_of_scope → short-circuit fixed refusal
     ├── 4. Assistant::ConfirmGate.evaluate → :open | :closed
     ├── 5. Assistant::OrchestratorAgent.new(chat:, category:, gate:, pending_summary:)
     │        RubyLLM::Agent — instructions + tools blocks evaluated per turn
     ├── 6. agent.ask(message)
     │        ruby_llm drives DeepSeek v4 Pro tool-use loop:
     │          ├── LLM emits tool_use blocks
     │          ├── Tool classes (Assistant::Tools::*) execute
     │          └── LLM emits final text response
     ├── 7. SessionStore: set/clear pending_action based on response
     └── 8. Assistant::Broadcaster.push → ChatChannel
\`\`\`

## Modules

| Module | Responsibility |
|---|---|
| `Assistant::Orchestrator` | Turn driver (service object) |
| `Assistant::OrchestratorAgent` | `RubyLLM::Agent` subclass — model, instructions, tools, inputs |
| `Assistant::CategoryClassifier` | Mistral Small classifier with structured output |
| `Assistant::ConfirmGate` | Regex-anchored affirmative/negative/confirmation matching |
| `Assistant::PromptBuilder` | `BASE_PROMPT`, `CONFIRMED_NUDGE`, `OUT_OF_SCOPE_REPLY` constants |
| `Assistant::ToolRegistry` | category × gate → tool classes |
| `Assistant::SessionStore` | `ai_session.pending_action` writer |
| `Assistant::Broadcaster` | `ChatChannel` push |
| `Assistant::SessionOrchestrator` | Transactional walk-in session creator (reused from v2) |
| `Assistant::Tools::*` | Nine `RubyLLM::Tool` subclasses (4 read, 5 write) |

## Tool inventory

**Reads (always available within category):**
- `find_customer`, `find_provider`, `find_service`, `list_queue`

**Writes (only when `ConfirmGate` is `:open`):**
- `create_customer`, `update_customer`, `queue_customer`,
  `start_walk_in_session`, `finish_session`

## Category → tools

| Category | Tools loaded |
|---|---|
| `:customer_ops` | find_customer + (writes: create/update_customer) |
| `:session_ops`  | find_customer, find_provider, find_service, list_queue + (writes: queue/start_walk_in/finish) |
| `:multi`        | all 9 tools |
| `:out_of_scope` | none (short-circuit) |

## Session state

`Assistant::Chat#ai_session` JSONB holds at most:
\`\`\`json
{ "pending_action": { "summary": "...", "category": "customer_ops", "set_at": "..." } }
\`\`\`

One-turn-sticky: cleared on next non-affirmative user message.

## LLM providers

| Job | Provider | Model |
|---|---|---|
| Classification | Mistral | `mistral-small-latest` |
| Orchestration (tool-use loop) | DeepSeek | `deepseek-v4-pro` |

DeepSeek registered as an OpenAI-compatible provider via `config/initializers/ruby_llm.rb`.

## See also

- v3 design spec: `docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`
- v3 implementation plan: `docs/superpowers/plans/2026-05-20-care-connect-v3.md`
- ADR 0014: `docs/adr/0014-llm-orchestrator-architecture.md`
- ADR 0013 (superseded): `docs/adr/0013-task-scoped-agent-architecture.md`
```

- [ ] **Step 2: Rewrite the "AI Agents" section of `CLAUDE.md`**

Find the existing `### AI Agents` section in `CLAUDE.md` and replace it with:

```markdown
### AI Agents (`app/domains/assistant/services/assistant/`)

v3 LLM-orchestrator architecture. v2 (state-machine agents) was removed in the v3 sunset. See `app/domains/assistant/ARCHITECTURE.md` for the full diagram.

- `Assistant::Orchestrator` — turn driver: classify (Mistral) → confirm gate → instantiate agent → ask → post-process.
- `Assistant::OrchestratorAgent` — `RubyLLM::Agent` subclass driving DeepSeek v4 Pro tool-use loop. Per-turn dynamic `instructions do...end` + `tools do...end` blocks.
- `Assistant::Tools::*` — 9 atomic `RubyLLM::Tool` subclasses (4 read + 5 write). No state machines.
- `Assistant::CategoryClassifier` — Mistral structured output → :customer_ops | :session_ops | :multi | :out_of_scope.
- `Assistant::ConfirmGate` — regex-anchored gate; `:open` only when prior turn set pending AND current user message is bare affirmative.
- `Assistant::SessionStore` — `ai_session.pending_action` writer (one-turn-sticky).
- `Assistant::SessionOrchestrator` — transactional walk-in session creator (reused from v2).

Two LLM providers: Mistral Small (classifier), DeepSeek v4 Pro (orchestrator tool-use). DeepSeek registered in `config/initializers/ruby_llm.rb`. Confirmation is regex-matched in `Assistant::ConfirmGate.affirmative?` — never LLM-decided.
```

- [ ] **Step 3: Amend ADR 0013**

Edit `docs/adr/0013-task-scoped-agent-architecture.md`. Add at the very top, immediately after the title:

```markdown
> **Status: SUPERSEDED by [ADR 0014](./0014-llm-orchestrator-architecture.md) on 2026-05-20.**
> The task-scoped agent architecture has been replaced by an LLM-orchestrator + atomic tools model.
```

- [ ] **Step 4: Create ADR 0014**

Create `docs/adr/0014-llm-orchestrator-architecture.md`:

```markdown
# ADR 0014: LLM-Orchestrator + Atomic Tools Architecture (v3)

**Date:** 2026-05-20
**Status:** Accepted
**Supersedes:** [ADR 0013](./0013-task-scoped-agent-architecture.md)

## Context

v2's task-scoped state-machine architecture was built when LLM tool-use was unreliable. With DeepSeek's native function-calling, the LLM can drive the conversation directly — composing tool calls, asking for missing fields, summarizing actions for confirmation — without bespoke agent state machines.

The "real assistant" feel staff want comes from letting the LLM compose. v2 had 9 hand-written agent classes and a TASK_MAP; v3 has 9 stateless tool classes and a turn-driver service.

## Decision

v3 architecture:

- `Assistant::Orchestrator` (turn driver) — classify → gate → instantiate agent → ask → post-process.
- `Assistant::OrchestratorAgent` (RubyLLM::Agent) — per-turn dynamic `instructions` + `tools` blocks driving DeepSeek v4 Pro.
- 9 atomic `RubyLLM::Tool` subclasses backed by existing AR models.
- Regex-anchored `ConfirmGate` enforces "no write tool without bare-affirmative confirmation."
- Pre-classifier (Mistral Small) selects category to slice the tool schema per turn.

Scope of the v3 POC: customer ops (find/create/update) + walk-in flows (find provider/service, queue, start/finish session). Orders, invoices, multi-intent planner, and Overview dashboard return in later phases.

## Consequences

**Positive:**
- 9 tool classes (~80 LoC avg) replace 9 agent classes + state-machine base + planner (~3000+ LoC v2 footprint).
- The LLM drives conversation flow naturally — no `:resolving → :confirming → :done` state transitions in code.
- Per-turn dynamic prompt slicing is cache-friendly for DeepSeek's prefix cache.
- Audit comes for free via `acts_as_chat`'s `assistant_messages` + `Assistant::ToolCall` records + existing `audited` / `public_activity` on AR models.

**Negative:**
- Two LLM providers in active use (Mistral + DeepSeek) instead of one.
- More LLM dependency in the hot path — every staff message hits Mistral (classify), and many hit DeepSeek (orchestrate).
- v2 features not yet ported (orders, invoices, planner, overview) — POC gap.

**Neutral:**
- Confirm-gate stays regex (same correctness/audit story as v2).
- Tool execution still uses existing AR models — no new domain models.

## Implementation

See `docs/superpowers/plans/2026-05-20-care-connect-v3.md` for the task-by-task plan.
```

- [ ] **Step 5: Clean up the spike tool from Task 1**

```bash
rm app/domains/assistant/services/assistant/tools/spike_echo.rb
```

Update or remove the Task-1 spike spec if it still references `SpikeEcho`. Since Task 19 rewrote the smoke spec to use the real `OrchestratorAgent`, this should already be done — verify by running:

Run: `with-rvm bin/rspec spec/domains/assistant/orchestrator_agent_smoke_spec.rb`
Expected: PASS without referencing `SpikeEcho`.

- [ ] **Step 6: Run rubocop on changed docs (only the ADR new file)**

Docs are markdown — no rubocop. But run the full assistant spec suite one more time:

Run: `with-rvm bin/rspec spec/domains/assistant/ spec/jobs/assistant/ spec/features/assistant/`
Expected: ALL PASS.

- [ ] **Step 7: Stage everything**

```
git add app/domains/assistant/ARCHITECTURE.md
git add CLAUDE.md
git add docs/adr/0013-task-scoped-agent-architecture.md
git add docs/adr/0014-llm-orchestrator-architecture.md
git status
```

For the deleted spike tool:
```
git rm app/domains/assistant/services/assistant/tools/spike_echo.rb
```

Suggested commit message: `📝 Task 23: docs (ARCHITECTURE, CLAUDE.md, ADR 0014) + spike cleanup`

---

## Final acceptance criteria

- [ ] `with-rvm bin/rspec spec/domains/assistant/ spec/jobs/assistant/ spec/features/assistant/` — all green
- [ ] `with-rvm bin/rubocop app/domains/assistant/ spec/domains/assistant/ spec/features/assistant/ spec/jobs/assistant/` — all green
- [ ] `app/domains/assistant/ai_agents/` no longer exists
- [ ] `app/domains/assistant/base_agent.rb` no longer exists
- [ ] `app/domains/assistant/needs_clarification.rb` no longer exists
- [ ] `app/domains/assistant/services/assistant/` contains: orchestrator.rb, orchestrator_agent.rb, category_classifier.rb, confirm_gate.rb, prompt_builder.rb, tool_registry.rb, session_store.rb, broadcaster.rb, session_orchestrator.rb, and tools/ with 9 tool files
- [ ] `config/initializers/ruby_llm.rb` registers DeepSeek as an OpenAI-compatible provider
- [ ] `app/domains/assistant/ARCHITECTURE.md` describes v3
- [ ] `CLAUDE.md` "AI Agents" section describes v3
- [ ] `docs/adr/0014-llm-orchestrator-architecture.md` exists
- [ ] `docs/adr/0013-task-scoped-agent-architecture.md` has "SUPERSEDED" header
- [ ] Cassettes for all LLM-touching specs are checked in

---

## Notes on assumptions verified-during-impl

Several AR-level details are best-guesses in this plan (tool implementations). Spec failures during each task will surface the actual model APIs:

- `Customer::Record.hybrid_search(...)` match column names (we use `["full_name"]`)
- `contact = customer.contacts.create!(category: ..., value: ...)` API (`HasManyContacts` concern)
- `customer.contacts.number&.value` accessor name
- `Calendar::Event.attendees` association direction (Customer + Provider join shape)
- `Calendar::Event.status` enum members and which represents "queued"
- `Calendar::Event` ↔ `Commerce::Order` association name (`order` vs `commerce_order`)
- `Catalog::Service` field names (`duration_minutes`, `price_cents`, `currency`)
- `Provider::Profile` ↔ `Calendar::Event` join for availability queries
- `Assistant::Chat` ↔ `Organization` path (`chat.organization` vs `chat.account.organization`)

Each is documented inline in the task where it matters, with the fallback strategy (read the relevant model).

---

## Risks

| Risk | Mitigation |
|---|---|
| DeepSeek provider config doesn't work via OpenAI-compat shim | Task 1 spike validates; alternative is to register DeepSeek as a custom provider via `RubyLLM::Provider` if available, or move to a different model |
| Re-instantiation safety fails (tool list leaks across turns) | Task 1 detects it; Task 20 swaps `Agent.new(chat:, ...)` → `Agent.find(chat.id, ...)` |
| Mistral classifier inconsistent on edge phrasings | Task 7 cassettes serve as regression suite; tune `SYSTEM_PROMPT` examples |
| Tool exception not caught by ruby_llm → orchestrator crash | Each tool's `execute` already rescues `ActiveRecord::*` and structured-error cases. Add a top-level `rescue StandardError` per tool if Task 22 reveals crashes |
| Cassette drift if LLM provider changes upstream | Routine — re-record with `RERECORD_CASSETTES=1` |
| Lost v2 features (orders, invoices, planner, overview) | Documented as POC gaps; come back in v3 Phase 2 |
