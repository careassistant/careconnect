# Orchestrator v3 Gap Fixes — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Address 9 in-scope gaps in the new two-agent (`DispatchAgent` + `ActorAgent`) Orchestrator pipeline so that write safety, lifecycle, parsing, and broadcast UX match (or exceed) the single-agent `call2` baseline.

**Architecture:** Two-agent coordinator pattern. DispatchAgent (DeepSeek) plans + emits structured JSON `{status, prompt, confirmation_message, tool_names}` using read-only callable tools + a prompt-embedded catalog of all 14 tools. ActorAgent (Mistral Small) executes a code-computed whitelist of tools (intersection of dispatch-named tools, category list, and a two-turn safety invariant). Orchestrator is transaction-wrapped and writes user-facing content explicitly to the parent chat; child dispatch/actor chats never broadcast.

**Tech Stack:** Rails 8 + `ros-apartment`, `ruby_llm` 1.14.1 + `ruby_llm-schema`, DeepSeek + Mistral via `ruby_llm`, RSpec + VCR + DatabaseCleaner.

**Spec:** `docs/superpowers/specs/2026-05-22-orchestrator-v3-gap-fixes-design.md`

---

## File map

| Path | Action | Responsibility |
|---|---|---|
| `app/domains/assistant/services/assistant/parsed_dispatch_response.rb` | **create** | Defensive parser for DispatchAgent's JSON output |
| `app/domains/assistant/services/assistant/dispatch_agent.rb` | modify | Reads-only callable tools; prompt gains catalog + `tool_names` schema field |
| `app/domains/assistant/services/assistant/actor_agent.rb` | modify | Accept `tool_whitelist` input; `tools do` returns the whitelist |
| `app/domains/assistant/services/assistant/orchestrator.rb` | modify | Replace `#call` body with new pipeline; remove `#call2` + dead helpers; add `compute_allowed_writes` |
| `app/domains/assistant/services/assistant/session_store.rb` | modify | `pending?` queries dispatch children; remove `set_pending` (or stub) |
| `app/domains/assistant/services/assistant/orchestrator_agent.rb` | **delete** | No longer referenced after `call2` removal |
| `spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb` | **create** | Unit specs for the parser |
| `spec/domains/assistant/services/assistant/orchestrator_spec.rb` | **create** | Unit spec for `compute_allowed_writes` |
| `spec/domains/assistant/orchestrator_flows_spec.rb` | modify | Add 6 new e2e scenarios for gap regressions |
| `app/domains/assistant/ARCHITECTURE.md` | (already updated) | Two-agent pipeline doc — done in spec-writing phase |

---

## Conventions

- **Ruby commands:** always prefix with `with-rvm` (per `~/.claude/RVM.md`).
- **Tests:** RSpec with FactoryBot + VCR; tenant `acme-test-01` is auto-active.
- **VCR:** LLM specs tagged `:mistral`/`:deepseek` use cassettes in `spec/cassettes/`. Rerecord with `RERECORD_CASSETTES=1` if dispatch prompt changes invalidate request bodies.
- **Commit style:** gitmoji prefix (✨ feature, ♻️ refactor, 🐛 fix, ✅ tests, 🔥 removal, 📝 docs). Single-line subject. No `Co-Authored-By` line per user preference.
- **Rubocop:** run `with-rvm bin/rubocop <changed files>` after each implementation step; fix offenses before committing.

---

## Task 1: Add `ParsedDispatchResponse` Struct (TDD)

**Files:**
- Create: `app/domains/assistant/services/assistant/parsed_dispatch_response.rb`
- Test: `spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb`

- [ ] **Step 1: Write the failing test**

Create `spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ParsedDispatchResponse do
  describe ".from_content" do
    it "parses a Hash with string keys" do
      result = described_class.from_content(
        "status" => "done",
        "prompt" => "call queue_customer",
        "confirmation_message" => "",
        "tool_names" => ["queue_customer", "start_queued_session"]
      )

      expect(result.status).to eq("done")
      expect(result.prompt).to eq("call queue_customer")
      expect(result.tool_names).to eq(["queue_customer", "start_queued_session"])
    end

    it "parses a Hash with symbol keys" do
      result = described_class.from_content(
        status: "confirmation",
        confirmation_message: "Carl OK?",
        prompt: "",
        tool_names: []
      )

      expect(result.status).to eq("confirmation")
      expect(result.confirmation_message).to eq("Carl OK?")
      expect(result.tool_names).to eq([])
    end

    it "parses a JSON string" do
      json = '{"status":"done","prompt":"go","confirmation_message":"","tool_names":["finish_session"]}'
      result = described_class.from_content(json)

      expect(result.status).to eq("done")
      expect(result.tool_names).to eq(["finish_session"])
    end

    it "returns EMPTY for invalid JSON" do
      result = described_class.from_content("not json{")

      expect(result.status).to be_nil
      expect(result.tool_names).to eq([])
    end

    it "returns EMPTY for nil" do
      result = described_class.from_content(nil)

      expect(result.status).to be_nil
      expect(result.confirmation_message).to eq("")
      expect(result.prompt).to eq("")
      expect(result.tool_names).to eq([])
    end

    it "coerces missing fields to safe defaults" do
      result = described_class.from_content("status" => "pending")

      expect(result.status).to eq("pending")
      expect(result.confirmation_message).to eq("")
      expect(result.prompt).to eq("")
      expect(result.tool_names).to eq([])
    end

    it "coerces tool_names to an array of strings" do
      result = described_class.from_content("tool_names" => [:queue_customer, "start_queued_session"])

      expect(result.tool_names).to eq(["queue_customer", "start_queued_session"])
    end
  end

  describe ".from" do
    it "reads .content off the response object" do
      response = double("response", content: {"status" => "done", "tool_names" => []})

      expect(described_class.from(response).status).to eq("done")
    end

    it "handles a nil response" do
      expect(described_class.from(nil).status).to be_nil
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb
```

Expected: FAIL with `NameError: uninitialized constant Assistant::ParsedDispatchResponse`.

- [ ] **Step 3: Write minimal implementation**

Create `app/domains/assistant/services/assistant/parsed_dispatch_response.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  ParsedDispatchResponse = Struct.new(:status, :confirmation_message, :prompt, :tool_names) do
    EMPTY = new(nil, "", "", []).freeze

    def self.from(response)
      from_content(response&.content)
    end

    def self.from_content(content)
      raw = case content
            when Hash   then content
            when String then safe_parse(content)
            end
      return EMPTY unless raw.is_a?(Hash)

      h = raw.with_indifferent_access
      new(
        h["status"].presence,
        h["confirmation_message"].to_s,
        h["prompt"].to_s,
        Array(h["tool_names"]).map(&:to_s)
      )
    end

    def self.safe_parse(string)
      JSON.parse(string)
    rescue JSON::ParserError
      nil
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb
```

Expected: 9 examples, 0 failures.

- [ ] **Step 5: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/parsed_dispatch_response.rb spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb
```

Fix any offenses (typically frozen_string, trailing whitespace, line length).

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/parsed_dispatch_response.rb \
        spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb
git commit -m "✨ Add ParsedDispatchResponse for safe dispatch JSON parsing"
```

---

## Task 2: Update ActorAgent to accept `tool_whitelist`

**Files:**
- Modify: `app/domains/assistant/services/assistant/actor_agent.rb`

- [ ] **Step 1: Modify ActorAgent inputs and tools block**

Open `app/domains/assistant/services/assistant/actor_agent.rb` and apply these edits:

Change line 9:
```ruby
inputs :category
```
to:
```ruby
inputs :category, :tool_whitelist
```

Change lines 101-103:
```ruby
tools do
  Assistant::ToolRegistry.for(category: category, gate: :open)
end
```
to:
```ruby
tools do
  Array(tool_whitelist)
end
```

The `tool_whitelist` is now passed by `Orchestrator#call` as an already-filtered array of Tool *classes*. ActorAgent no longer consults `ToolRegistry` directly.

- [ ] **Step 2: Verify the file compiles (autoloads)**

```bash
with-rvm bin/rails runner 'Rails.application.eager_load!; puts Assistant::ActorAgent.inputs.inspect'
```

Expected: prints `[:category, :tool_whitelist]` (or the equivalent input keys depending on ruby_llm internals — verify both are listed).

- [ ] **Step 3: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/actor_agent.rb
```

- [ ] **Step 4: Commit**

```bash
git add app/domains/assistant/services/assistant/actor_agent.rb
git commit -m "♻️ ActorAgent: accept tool_whitelist input, drop category-wide tool load"
```

---

## Task 3: Update DispatchAgent — schema, callable tools, prompt catalog

**Files:**
- Modify: `app/domains/assistant/services/assistant/dispatch_agent.rb`

This task has three parts: schema field, callable tool filter, and prompt updates. All three live in one file; do them together and commit once.

- [ ] **Step 1: Add `tool_names` to the schema**

Open `app/domains/assistant/services/assistant/dispatch_agent.rb`. Find the `schema do ... end` block (lines 13-17):

```ruby
schema do
  string :status, description: "status: pending, confirmation, done"
  string :prompt, description: "LLM Prompt"
  string :confirmation_message, description: "confirmation message"
end
```

Replace with:

```ruby
schema do
  string :status, description: "status: pending, confirmation, done"
  string :prompt, description: "LLM Prompt for ActorAgent"
  string :confirmation_message, description: "User-facing message shown to staff"
  array  :tool_names, of: :string, description: "Tool names ActorAgent should be allowed to call (e.g. ['queue_customer','start_queued_session'])"
end
```

> If `ruby_llm-schema` does not support the `array :name, of: :string` form, fall back to `string :tool_names_csv, description: "Comma-separated tool names"` and split in `ParsedDispatchResponse`. Verify against the existing schema usage in the codebase before falling back.

- [ ] **Step 2: Filter callable tools to reads only**

Find the `tools do ... end` block (lines 205-207):

```ruby
tools do
  Assistant::ToolRegistry.for(category: category, gate: :open)
end
```

Replace with:

```ruby
tools do
  Assistant::ToolRegistry.for(category: category, gate: :open).select(&:read?)
end
```

- [ ] **Step 3: Update prompt — replace "no tools" line + add tool catalog**

In the `instructions do` block, find the line:
```
emit a structured JSON payload for ActorAgent to execute. You do NOT call any tools.
```

Replace with:
```
emit a structured JSON payload for ActorAgent to execute. You may call READ tools
(find_*, list_*, count_*, orders_summary_today) to gather facts. WRITE tools
(create_customer, update_customer, queue_customer, start_queued_session,
finish_session, add_item_to_order) can only be executed by ActorAgent — you cannot
call them yourself.
```

Then, add a "## Tool catalog" section immediately after the "## Output schema" section. The catalog enumerates every tool from `Assistant::ToolRegistry::TOOL_CLASSES` so dispatch knows what ActorAgent can do:

Insert this block after the existing `Status meanings:` paragraph and before the `## What requires confirmation` section:

```
## Tool catalog

ActorAgent can call any of these tools when you name them in `tool_names`:

  find_customer            — read  — Look up a customer by name/code/phone/email
  find_provider            — read  — Look up a provider by name or P-code
  find_service             — read  — Resolve a service name to a SVC-code
  list_queue               — read  — List upcoming queued sessions
  list_available_providers — read  — Providers who are not currently in session
  find_active_session      — read  — Look up an in-session event for a customer
  count_walk_ins_today     — read  — Count of walk-in sessions today
  count_new_customers_today — read — Count of customers created today
  orders_summary_today     — read  — Revenue summary for today
  create_customer          — write — Create a new customer record
  update_customer          — write — Update an existing customer record
  queue_customer           — write — Add a customer to the queue
  start_queued_session     — write — Promote a queued customer to in_session
  finish_session           — write — Close an in-session event
  add_item_to_order        — write — Add a service or product to an existing order
```

- [ ] **Step 4: Update "Building the ActorAgent prompt" section**

Find the section "## Building the ActorAgent prompt (status \"done\")". After the existing bullet list ("The resolved customer id…"), add a new bullet:

```
  - `tool_names`: the exact tool names ActorAgent will need (e.g.
    ["queue_customer", "start_queued_session"] or ["count_walk_ins_today"]).
    Only include tools you actually instruct ActorAgent to call.
```

- [ ] **Step 5: Update Examples 3, 4 (if present), 6, 7 to include `tool_names`**

For every example whose `status` is `"done"`, add `"tool_names": [...]` matching the prompt's named tools. For `confirmation`/`pending` examples, `tool_names` may be omitted (defaults to `[]`).

Example 3:
```json
{
  "status": "done",
  "confirmation_message": "",
  "tool_names": ["queue_customer", "start_queued_session"],
  "prompt": "Staff confirmed. Execute the following write tools in order:\n1. queue_customer(customer_id=\"C-AAA1\", provider_id=\"P9N1Q\", service_codes=[\"SVC-HRCT\"])\n2. start_queued_session(event_id=<returned by step 1>, provider_id=\"P9N1Q\", service_codes=[\"SVC-HRCT\"])\nDo not ask for confirmation again."
}
```

Example 4 (read-only):
```json
{
  "status": "done",
  "confirmation_message": "",
  "tool_names": ["count_walk_ins_today"],
  "prompt": "Staff asked: how many walk-ins today? Call count_walk_ins_today and narrate the result concisely. No confirmation needed — this is a read-only request."
}
```

Example 6 (full report):
```json
{
  "status": "done",
  "confirmation_message": "",
  "tool_names": ["list_queue", "count_walk_ins_today", "count_new_customers_today", "orders_summary_today"],
  "prompt": "Staff asked for a full status report. Call all four read tools in any order: list_queue, count_walk_ins_today, count_new_customers_today, orders_summary_today. Narrate the results in 3–5 lines covering: who is currently waiting (with codes), total walk-ins, new-customer trend, and revenue so far. Include \"as of HH:MM\" so staff knows how fresh the data is. No confirmation needed — this is read-only."
}
```

Example 7 (scoped report):
```json
{
  "status": "done",
  "confirmation_message": "",
  "tool_names": ["count_walk_ins_today"],
  "prompt": "Staff asked: how many walk-ins today? Call count_walk_ins_today and narrate the result in one or two sentences. Include \"as of HH:MM\" so staff knows how fresh the data is. No confirmation needed — this is read-only."
}
```

- [ ] **Step 6: Verify autoload**

```bash
with-rvm bin/rails runner 'Rails.application.eager_load!; tools = Assistant::DispatchAgent.tools.call; puts tools.map(&:name).inspect'
```

Expected: a list containing only read tools (no `create_customer`, `queue_customer`, etc.).

> Note: `Assistant::DispatchAgent.tools.call` may not be the exact accessor — adjust to whatever ruby_llm exposes for inspecting the `tools do` block result. The intent is to confirm reads-only filtering works.

- [ ] **Step 7: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/dispatch_agent.rb
```

- [ ] **Step 8: Commit**

```bash
git add app/domains/assistant/services/assistant/dispatch_agent.rb
git commit -m "♻️ DispatchAgent: reads-only callable tools, tool catalog in prompt, tool_names in schema"
```

---

## Task 4: Add `Orchestrator#compute_allowed_writes` (TDD)

**Files:**
- Modify: `app/domains/assistant/services/assistant/orchestrator.rb`
- Create: `spec/domains/assistant/services/assistant/orchestrator_spec.rb`

- [ ] **Step 1: Write the failing test**

Create `spec/domains/assistant/services/assistant/orchestrator_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Orchestrator do
  describe "#compute_allowed_writes" do
    subject(:orchestrator) { described_class.new }

    let(:full_session_ops) { Assistant::ToolRegistry.for(category: :session_ops, gate: :open) }
    let(:queue_class) { Assistant::Tools::QueueCustomer }
    let(:start_class) { Assistant::Tools::StartQueuedSession }
    let(:find_customer) { Assistant::Tools::FindCustomer }

    it "returns named writes when both invariants hold" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: %w[queue_customer start_queued_session],
        category: :session_ops,
        gate: :open,
        prior_status: "confirmation"
      )

      expect(result).to include(queue_class, start_class)
    end

    it "strips writes when prior_status is not confirmation" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: %w[queue_customer start_queued_session find_customer],
        category: :session_ops,
        gate: :open,
        prior_status: nil
      )

      expect(result).to include(find_customer)
      expect(result).not_to include(queue_class)
      expect(result).not_to include(start_class)
    end

    it "strips writes when gate is closed" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: %w[queue_customer find_customer],
        category: :session_ops,
        gate: :closed,
        prior_status: "confirmation"
      )

      expect(result).to include(find_customer)
      expect(result).not_to include(queue_class)
    end

    it "filters tools not in the category whitelist" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: %w[queue_customer count_walk_ins_today],
        category: :customer_ops,  # does NOT include queue_customer or count_walk_ins_today
        gate: :open,
        prior_status: "confirmation"
      )

      expect(result).to be_empty
    end

    it "tolerates unknown tool names by ignoring them" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: %w[queue_customer ghost_tool],
        category: :session_ops,
        gate: :open,
        prior_status: "confirmation"
      )

      expect(result).to include(queue_class)
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/orchestrator_spec.rb
```

Expected: FAIL with `NoMethodError: undefined method 'compute_allowed_writes'`.

- [ ] **Step 3: Implement `compute_allowed_writes`**

Open `app/domains/assistant/services/assistant/orchestrator.rb`. Add the method to the `private` section (we will rewrite `#call` itself in Task 7; for now just add the helper):

```ruby
def compute_allowed_writes(named:, category:, gate:, prior_status:)
  full        = Assistant::ToolRegistry.for(category: category, gate: :open)
  named_syms  = Array(named).map(&:to_sym).to_set
  class_to_sym = Assistant::ToolRegistry::TOOL_CLASSES.invert
  named_set   = full.select { |klass| named_syms.include?(class_to_sym[klass]) }

  return named_set.reject(&:write?) unless prior_status == "confirmation" && gate == :open

  named_set
end
```

> The accessor question raised in spec §9: we use `TOOL_CLASSES.invert` to map class → symbol name because `TOOL_CLASSES` keys are symbols. This is the canonical lookup and avoids depending on a `tool_name` accessor that may or may not exist on the Tool class.

Make sure `require "set"` is available (Rails autoloads `Set`, but verify by running the spec).

- [ ] **Step 4: Run test to verify it passes**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/orchestrator_spec.rb
```

Expected: 5 examples, 0 failures.

- [ ] **Step 5: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/orchestrator.rb spec/domains/assistant/services/assistant/orchestrator_spec.rb
```

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/orchestrator.rb \
        spec/domains/assistant/services/assistant/orchestrator_spec.rb
git commit -m "✨ Orchestrator: add compute_allowed_writes safety floor"
```

---

## Task 5: Add Orchestrator helpers — `dispatch_open?`, `close_dispatch!`, `dispatch_user_turns`, `previous_dispatch_status`

**Files:**
- Modify: `app/domains/assistant/services/assistant/orchestrator.rb`

These are simple helpers consumed by the new `#call`. We add them BEFORE rewriting `#call` so Task 7 can call them directly.

- [ ] **Step 1: Add helpers**

Open `app/domains/assistant/services/assistant/orchestrator.rb`. In the `private` section, add:

```ruby
def dispatch_open?(chat)
  chat.children.status_open.where(agent: DispatchAgent.name).exists?
end

def close_dispatch!(chat)
  chat.children.status_open.where(agent: DispatchAgent.name).each(&:status_closed!)
end

def dispatch_user_turns(chat_dispatch)
  chat_dispatch.assistant_messages.where(role: "user").count
end

def previous_dispatch_status(chat_dispatch)
  msg = chat_dispatch.assistant_messages.where(role: "assistant").order(:created_at).last
  return nil unless msg

  parsed = Assistant::ParsedDispatchResponse.from_content(msg.content)
  return nil unless %w[confirmation pending done].include?(parsed.status)

  parsed.status
end
```

> Note: `chat.assistant_messages` is the `acts_as_chat`-provided association (see `chat.rb:5`). Do NOT use `chat.messages` (it's defined inside `has_many :children do ... end` and refers to children's messages collectively).

- [ ] **Step 2: Verify autoload**

```bash
with-rvm bin/rails runner 'puts Assistant::Orchestrator.new.send(:dispatch_open?, Assistant::Chat.new).inspect'
```

Expected: prints `false` (no chat saved, no children).

- [ ] **Step 3: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/orchestrator.rb
```

- [ ] **Step 4: Commit**

```bash
git add app/domains/assistant/services/assistant/orchestrator.rb
git commit -m "✨ Orchestrator: add dispatch lifecycle + prior-status helpers"
```

---

## Task 6: Rewrite `SessionStore.pending?` to use dispatch children

**Files:**
- Modify: `app/domains/assistant/services/assistant/session_store.rb`

We change the semantics so existing callers (orchestrator flows spec) keep working without modification.

- [ ] **Step 1: Rewrite `pending?`**

Open `app/domains/assistant/services/assistant/session_store.rb`. Replace the entire module body with:

```ruby
module Assistant
  module SessionStore
    module_function

    def pending?(chat)
      chat.children.status_open.where(agent: DispatchAgent.name).exists?
    end

    # Legacy no-ops retained so callers don't crash during the transition.
    # Removed entirely once Orchestrator#call2 is deleted (Task 9).
    def set_pending(_chat, **_kwargs); end

    def clear_pending(chat)
      chat.children.status_open.where(agent: DispatchAgent.name).each(&:status_closed!)
    end
  end
end
```

- [ ] **Step 2: Quick sanity check — run a single existing orchestrator flow spec**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Queue a customer end-to-end"
```

> This will likely FAIL because `Orchestrator#call` still uses `update_pending` and `ai_session.pending_action`. That's expected at this point — we're about to rewrite `#call` in Task 7. The point of this step is just to confirm `SessionStore.pending?` doesn't crash with the new query. If you see an error mentioning `SessionStore.pending?` specifically (not the orchestrator's other broken state), investigate before proceeding.

- [ ] **Step 3: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/session_store.rb
```

- [ ] **Step 4: Commit**

```bash
git add app/domains/assistant/services/assistant/session_store.rb
git commit -m "♻️ SessionStore.pending?: backed by open dispatch child chat"
```

---

## Task 7: Rewrite `Orchestrator#call` to the new pipeline

**Files:**
- Modify: `app/domains/assistant/services/assistant/orchestrator.rb`

This is the central change. It replaces `#call`, adds constants, and uses the helpers from Tasks 4 and 5.

- [ ] **Step 1: Add new constants**

Open `app/domains/assistant/services/assistant/orchestrator.rb`. Near the existing `NEGATIVE_REPLY` constant, add:

```ruby
MAX_DISPATCH_TURNS  = 10
ITERATION_CAP_REPLY = "I'm having trouble narrowing this down — could you restate the request?"
PARSE_FAILURE_REPLY = "I didn't catch that — could you restate the request?"
```

- [ ] **Step 2: Replace the body of `#call`**

Replace the current `def call(chat:, message:) ... end` method (lines 25-47) with:

```ruby
def call(chat:, message:)
  ActiveRecord::Base.transaction do
    if ConfirmGate.negative?(message) && dispatch_open?(chat)
      close_dispatch!(chat)
      next chat.add_message(role: :assistant, content: NEGATIVE_REPLY)
    end

    category = resolve_category(chat, message)
    if category == :out_of_scope
      close_dispatch!(chat)
      next chat.add_message(role: :assistant, content: PromptBuilder::OUT_OF_SCOPE_REPLY)
    end

    gate          = ConfirmGate.evaluate(chat, message)
    chat_dispatch = resolve_chat_dispatch(chat, category)

    if dispatch_user_turns(chat_dispatch) >= MAX_DISPATCH_TURNS
      chat_dispatch.status_closed!
      next chat.add_message(role: :assistant, content: ITERATION_CAP_REPLY)
    end

    prior_status  = previous_dispatch_status(chat_dispatch)
    dispatch_resp = chat_dispatch.ask(message)
    parsed        = ParsedDispatchResponse.from(dispatch_resp)

    case parsed.status
    when "done"
      allowed = compute_allowed_writes(
        named:        parsed.tool_names,
        category:     category,
        gate:         gate,
        prior_status: prior_status
      )
      actor_chat = ActorAgent.create_agent!(
        parent:         chat,
        category:       category,
        tool_whitelist: allowed
      )
      actor_resp = actor_chat.ask(parsed.prompt)
      actor_chat.status_closed!
      chat_dispatch.status_closed!
      chat.add_message(role: :assistant, content: actor_resp.content)
    when "confirmation", "pending"
      chat.add_message(role: :assistant, content: parsed.confirmation_message)
    else
      chat.add_message(role: :assistant, content: PARSE_FAILURE_REPLY)
    end
  end
end
```

> Notes:
> - `next` inside a `transaction do` block returns from the block. The block's return value becomes the transaction's return value, which becomes `#call`'s return.
> - `chat.add_message(role:, content:)` is the `acts_as_chat` API per the ruby_llm convention. It both persists and triggers the `after_commit` broadcast (guarded by `parent_chat?` for child chats).

- [ ] **Step 3: Run one existing e2e spec end-to-end**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Queue a customer end-to-end"
```

Expected: PASS (or, if VCR cassette was recorded against the old DispatchAgent prompt, it may need rerecord — see step 4).

- [ ] **Step 4: If cassettes fail, rerecord**

If the spec fails because the dispatch prompt changes broke cassette matching:

```bash
RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Queue a customer end-to-end"
```

Verify the rerecorded cassette in `spec/cassettes/features/assistant/v3_queue_customer.yml`. Commit cassette changes separately if substantial.

- [ ] **Step 5: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/orchestrator.rb
```

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/orchestrator.rb
git commit -m "✨ Orchestrator#call: two-agent pipeline with safety floor + parent-only broadcast"
```

If cassettes were rerecorded, commit them as well:

```bash
git add spec/cassettes/features/assistant/
git commit -m "✅ Rerecord orchestrator flow cassettes against new DispatchAgent prompt"
```

---

## Task 8: Run the full orchestrator flows spec to find further cassette drift

**Files:**
- Modify (possibly): `spec/cassettes/features/assistant/*.yml`

- [ ] **Step 1: Run the full file**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

- [ ] **Step 2: Diagnose failures**

For each failure:
- If it's "raw JSON in reply" — orchestrator regression; revisit Task 7.
- If it's "cassette mismatch / missing request" — rerecord (step 3).
- If it's "expected to set pending true / false" — verify `SessionStore.pending?` from Task 6 is wired to the same `chat` reload pattern the spec uses.

- [ ] **Step 3: Rerecord cassettes for any failing scenarios**

```bash
RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "<scenario name>"
```

Repeat until all pass.

- [ ] **Step 4: Commit rerecorded cassettes**

```bash
git add spec/cassettes/features/assistant/
git commit -m "✅ Rerecord assistant flow cassettes for two-agent pipeline"
```

---

## Task 9: Delete `call2`, dead helpers, and `OrchestratorAgent`

**Files:**
- Modify: `app/domains/assistant/services/assistant/orchestrator.rb`
- Delete: `app/domains/assistant/services/assistant/orchestrator_agent.rb`

- [ ] **Step 1: Verify `OrchestratorAgent` has no remaining references**

```bash
rtk grep -rn "OrchestratorAgent" app/ spec/ config/ lib/
```

Expected: only matches inside `orchestrator.rb` (the `call2` method) and inside `orchestrator_agent.rb` (the class definition itself). If any other files reference it, surface them and stop — they need migration first.

- [ ] **Step 2: Delete `#call2` and dead helpers from Orchestrator**

In `app/domains/assistant/services/assistant/orchestrator.rb`, delete:
- The entire `def call2(chat:, message:) ... end` method
- `def update_pending(...)` 
- `def write_tool_fired?(...)`
- `def extract_tool_calls(...)`
- `def extract_tool_name(...)`
- `def pending_summary(...)`
- `def pending_category(...)`

Keep:
- `def call`
- `def resolve_category`
- `def resolve_gate`  *(still computes the gate for `#call`)*
- `def pending_dispatch_agent`, `def resolve_chat_dispatch`, `def execute_actor_agent` — keep if still used; otherwise inline what's left into `#call`. (After Task 7's rewrite, `execute_actor_agent` is inlined inside the `when "done"` branch; the helper version is no longer called. Delete it. `pending_dispatch_agent` and `resolve_chat_dispatch` are still used.)

- [ ] **Step 3: Delete `OrchestratorAgent`**

```bash
git rm app/domains/assistant/services/assistant/orchestrator_agent.rb
```

- [ ] **Step 4: Run the full orchestrator flow spec one more time**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: all green (assuming Tasks 7-8 already pass).

- [ ] **Step 5: Run rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/orchestrator.rb
```

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/orchestrator.rb
git commit -m "🔥 Remove Orchestrator#call2 + OrchestratorAgent + dead pending helpers"
```

---

## Task 10: E2E spec — Safety bypass attempt (Gap 1 regression)

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`

- [ ] **Step 1: Add the describe block**

Append the following describe block to `spec/domains/assistant/orchestrator_flows_spec.rb` (after the last existing block, before the final `end`):

```ruby
  describe "Safety invariant — bare 'yes' with no prior confirmation" do
    let!(:john) { create(:customer_record, name: "John Smith") }

    it "does NOT fire any write tool when 'yes' arrives with no open dispatch",
      vcr: {
        cassette_name: "features/assistant/v3_safety_bare_yes",
        match_requests_on: %i[method uri]
      } do
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false

      expect do
        Assistant::Orchestrator.call(chat: chat, message: "yes")
      end.to change(Calendar::Event, :count).by(0)

      reply = chat.reload.assistant_messages.where(role: "assistant").last.content
      expect(reply).to be_present
      expect(reply).not_to match(/confirm/i)  # not asking for confirmation either — there's nothing to confirm
    end
  end
```

- [ ] **Step 2: Record the cassette**

```bash
RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "bare 'yes' with no prior confirmation"
```

- [ ] **Step 3: Replay the cassette**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "bare 'yes' with no prior confirmation"
```

Expected: PASS.

- [ ] **Step 4: Commit**

```bash
git add spec/domains/assistant/orchestrator_flows_spec.rb spec/cassettes/features/assistant/v3_safety_bare_yes.yml
git commit -m "✅ e2e: safety floor blocks bare 'yes' with no open dispatch"
```

---

## Task 11: E2E spec — Dispatch cancellation on "no" (Gap 7 regression)

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`

- [ ] **Step 1: Add the describe block**

Append:

```ruby
  describe "Dispatch cancellation on 'no'" do
    let!(:carl) { create(:customer_record, name: "Carl Cancel") }

    it "closes the dispatch chat and creates no Calendar::Event when staff says 'no'",
      vcr: {
        cassette_name: "features/assistant/v3_dispatch_cancel",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:id].present? ? carl : orig.call(**args)
      end

      Assistant::Orchestrator.call(chat: chat, message: "queue Carl")
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      expect do
        Assistant::Orchestrator.call(chat: chat, message: "no")
      end.to change(Calendar::Event, :count).by(0)

      reply = chat.reload.assistant_messages.where(role: "assistant").last.content
      expect(reply).to match(/cancel/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
      expect(chat.reload.children.where(agent: "Assistant::DispatchAgent").status_closed.count).to be >= 1
    end
  end
```

- [ ] **Step 2: Record and verify**

```bash
RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Dispatch cancellation on 'no'"
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Dispatch cancellation on 'no'"
```

Expected: PASS.

- [ ] **Step 3: Commit**

```bash
git add spec/domains/assistant/orchestrator_flows_spec.rb spec/cassettes/features/assistant/v3_dispatch_cancel.yml
git commit -m "✅ e2e: 'no' closes dispatch and creates no events"
```

---

## Task 12: E2E spec — Parse failure fallback (Gap 4 regression)

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`

This spec stubs `chat_dispatch.ask` (no LLM call). No cassette needed.

- [ ] **Step 1: Add the describe block**

Append:

```ruby
  describe "Dispatch parse failure" do
    it "broadcasts the parse-failure reply and does not raise when dispatch returns garbage" do
      garbage_response = double("response", content: "not even close to json{{{")
      allow_any_instance_of(Assistant::DispatchAgent).to receive(:ask).and_return(garbage_response)

      expect {
        Assistant::Orchestrator.call(chat: chat, message: "queue Carl")
      }.not_to raise_error

      reply = chat.reload.assistant_messages.where(role: "assistant").last.content
      expect(reply).to eq(Assistant::Orchestrator::PARSE_FAILURE_REPLY)
    end
  end
```

> The describe is intentionally NOT tagged `:deepseek`/`:mistral` because the LLM call is stubbed. If the spec hits the Mistral classifier (CategoryClassifier) first, you may need to tag it `:mistral` and record a small cassette for just the classifier call, OR additionally stub `CategoryClassifier.classify` to return `:customer_ops`. Prefer the stub for hermeticity:

```ruby
allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:customer_ops)
```

Insert this stub immediately before the `Orchestrator.call` line.

- [ ] **Step 2: Run the spec**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Dispatch parse failure"
```

Expected: PASS.

- [ ] **Step 3: Commit**

```bash
git add spec/domains/assistant/orchestrator_flows_spec.rb
git commit -m "✅ e2e: dispatch parse failure degrades to clarification reply"
```

---

## Task 13: E2E spec — Iteration cap (Gap 11 regression)

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`

- [ ] **Step 1: Add the describe block**

Append:

```ruby
  describe "Dispatch iteration cap" do
    it "force-closes the dispatch and broadcasts the cap reply after 10 user turns" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:customer_ops)

      # Stage a dispatch chat with 10 user messages already.
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
      10.times { dispatch.assistant_messages.create!(role: :user, content: "hi") }

      Assistant::Orchestrator.call(chat: chat, message: "hi again")

      reply = chat.reload.assistant_messages.where(role: "assistant").last.content
      expect(reply).to eq(Assistant::Orchestrator::ITERATION_CAP_REPLY)
      expect(dispatch.reload.status_closed?).to be true
    end
  end
```

- [ ] **Step 2: Run the spec**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Dispatch iteration cap"
```

Expected: PASS.

- [ ] **Step 3: Commit**

```bash
git add spec/domains/assistant/orchestrator_flows_spec.rb
git commit -m "✅ e2e: dispatch iteration cap forces fallback + close"
```

---

## Task 14: E2E spec — ActorAgent whitelist enforcement (Gap 9 regression)

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`

This spec verifies the wiring: dispatch's `tool_names` populates the actor's tool_whitelist. We reuse the existing "Queue a customer end-to-end" cassette by stubbing the cassette playback and inspecting the ActorAgent instantiation.

- [ ] **Step 1: Add the describe block**

Append:

```ruby
  describe "ActorAgent tool whitelist" do
    let!(:carl) { create(:customer_record, name: "Carl Whitelist") }

    it "passes a constrained tool_whitelist to ActorAgent matching dispatch's tool_names",
      vcr: {
        cassette_name: "features/assistant/v3_queue_customer",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:id].present? ? carl : orig.call(**args)
      end

      whitelist_captured = nil
      original_create = Assistant::ActorAgent.method(:create_agent!)
      allow(Assistant::ActorAgent).to receive(:create_agent!) do |**kwargs|
        whitelist_captured = kwargs[:tool_whitelist]
        original_create.call(**kwargs)
      end

      Assistant::Orchestrator.call(chat: chat, message: "queue Carl")
      Assistant::Orchestrator.call(chat: chat, message: "yes")

      expect(whitelist_captured).to be_an(Array)
      expect(whitelist_captured).not_to be_empty
      # The whitelist for a "queue Carl" flow should contain queue_customer (write)
      # since the prior turn was confirmation and the user said yes.
      expect(whitelist_captured).to include(Assistant::Tools::QueueCustomer)
      # And it should NOT contain unrelated writes the dispatch didn't name.
      expect(whitelist_captured).not_to include(Assistant::Tools::FinishSession)
    end
  end
```

- [ ] **Step 2: Run the spec**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "ActorAgent tool whitelist"
```

Expected: PASS. If cassette mismatch, rerecord per Task 8.

- [ ] **Step 3: Commit**

```bash
git add spec/domains/assistant/orchestrator_flows_spec.rb
git commit -m "✅ e2e: ActorAgent receives dispatch-named tool whitelist"
```

---

## Task 15: E2E spec — Dispatch chat closes after done (Gap 5 regression)

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`

- [ ] **Step 1: Add the describe block**

Append:

```ruby
  describe "Dispatch chat lifecycle" do
    let!(:carl) { create(:customer_record, name: "Carl Lifecycle") }

    it "closes the dispatch child chat after status: done completes",
      vcr: {
        cassette_name: "features/assistant/v3_queue_customer",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:id].present? ? carl : orig.call(**args)
      end

      Assistant::Orchestrator.call(chat: chat, message: "queue Carl")
      open_dispatches = chat.reload.children.status_open.where(agent: "Assistant::DispatchAgent")
      expect(open_dispatches.count).to eq(1)

      Assistant::Orchestrator.call(chat: chat, message: "yes")
      open_dispatches = chat.reload.children.status_open.where(agent: "Assistant::DispatchAgent")
      expect(open_dispatches.count).to eq(0)

      closed_dispatches = chat.reload.children.where(agent: "Assistant::DispatchAgent")
                                              .where(status: Assistant::Chat.statuses[:closed])
      expect(closed_dispatches.count).to be >= 1
    end
  end
```

- [ ] **Step 2: Run the spec**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "closes the dispatch child chat"
```

Expected: PASS.

- [ ] **Step 3: Commit**

```bash
git add spec/domains/assistant/orchestrator_flows_spec.rb
git commit -m "✅ e2e: dispatch chat closes after status: done"
```

---

## Task 16: Final full-suite verification

**Files:** None — verification only.

- [ ] **Step 1: Run the whole orchestrator flows spec**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: 14 examples (7 existing + 6 new + 1 baseline scoped report variant) or however many your file has after additions — all green.

- [ ] **Step 2: Run the new unit specs**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb \
                            spec/domains/assistant/services/assistant/orchestrator_spec.rb
```

Expected: 14 examples (9 + 5), 0 failures.

- [ ] **Step 3: Run the full assistant domain spec**

```bash
with-rvm bundle exec rspec spec/domains/assistant/
```

Expected: all green. If any spec outside the orchestrator flow file fails, it likely references `OrchestratorAgent`, `SessionStore.set_pending`, or `ai_session.pending_action` directly — investigate and migrate.

- [ ] **Step 4: Run rubocop across all changed files**

```bash
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/orchestrator.rb \
  app/domains/assistant/services/assistant/dispatch_agent.rb \
  app/domains/assistant/services/assistant/actor_agent.rb \
  app/domains/assistant/services/assistant/session_store.rb \
  app/domains/assistant/services/assistant/parsed_dispatch_response.rb \
  spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb \
  spec/domains/assistant/services/assistant/orchestrator_spec.rb \
  spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: no offenses (or only offenses you accept and document).

- [ ] **Step 5: Run the full project lint/test suite (optional but recommended)**

```bash
with-rvm bin/rake -m
```

Expected: all green.

- [ ] **Step 6: Commit any final cleanup**

If any small fixes came out of the verification (rubocop, missed callers), commit them:

```bash
git add -p   # review and stage piece by piece
git commit -m "🚨 Rubocop + cleanup after orchestrator gap fixes"
```

---

## Out of scope (deferred)

- **Gap 10 — Mistral on ActorAgent.** Tracked as a future model-swap evaluation. Re-measure once Mistral Small's tool-use is observed under the new whitelist constraint.
- **Removing `ai_session.pending_action` column.** Writes are gone after this plan; column cleanup is a future migration.
- **Streaming responses, fork-subagent variant, agent memory persistence.** OpenClaude features not adopted in this round.
- **Audit hook for dispatch→actor handoff.** The chat message log already captures the JSON; structured handoff record deferred.

---

## Self-review notes

- **Spec coverage:** Gaps 1, 2, 3, 4, 5, 6, 7, 8, 9, 11 each map to at least one task (cross-referenced in the spec §5). Gap 3 is covered by the parent-only broadcast guard (already in place per `Assistant::Message`) plus the Orchestrator's explicit `parent.add_message` calls in Task 7.
- **No placeholders:** Every step contains code, an exact command, or a concrete verification check.
- **Type consistency:** `compute_allowed_writes` uses `TOOL_CLASSES.invert` for symbol lookup — consistent across Tasks 4 and 7. `parsed.tool_names` is an Array of Strings — produced in Task 1, consumed in Tasks 4 and 7.
- **Removed scope items deletion ordering:** Task 9 (deletion of `call2`, `OrchestratorAgent`) is intentionally placed AFTER Task 7 (`#call` rewrite) and Task 8 (cassette stabilization) so we never have a broken intermediate state.
