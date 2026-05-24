# Trusted Write Tools Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Introduce a `trusted?` classification on four write tools so they execute in a single user turn (announcement → result), without requiring the staff to confirm.

**Architecture:** Add `def self.trusted? = true` to `CreateCustomer`, `QueueCustomer`, `StartQueuedSession`, `AddItemToOrder`. DispatchAgent emits a new `"auto"` status for these tools (with a brief announcement as `confirmation_message`). Orchestrator adds the announcement message then immediately runs ActorAgent — two assistant messages in one turn. `compute_allowed_writes` allows trusted writes through regardless of gate state. Non-trusted writes (`UpdateCustomer`, `FinishSession`) are unchanged.

**Tech Stack:** Ruby on Rails, RubyLLM, RSpec, VCR cassettes, DeepSeek structured output (DispatchAgent).

---

## File Map

| File | Change |
|------|--------|
| `app/domains/assistant/services/assistant/tools/create_customer.rb` | Add `trusted? = true`, remove "ALWAYS confirm" from description |
| `app/domains/assistant/services/assistant/tools/queue_customer.rb` | Add `trusted? = true` |
| `app/domains/assistant/services/assistant/tools/start_queued_session.rb` | Add `trusted? = true` |
| `app/domains/assistant/services/assistant/tools/add_item_to_order.rb` | Add `trusted? = true` |
| `app/domains/assistant/services/assistant/tools/finish_session.rb` | Add `trusted? = false` |
| `app/domains/assistant/services/assistant/tools/update_customer.rb` | Add `trusted? = false` |
| `app/domains/assistant/services/assistant/tool_registry.rb` | `tools` method: emit `"auto"` type for trusted tools, sort read → auto → write |
| `app/domains/assistant/services/assistant/orchestrator.rb` | `route_dispatch` adds `"auto"` case; `compute_allowed_writes` allows trusted writes through |
| `app/domains/assistant/services/assistant/dispatch_agent.rb` | Schema + prompt: teach `"auto"` status, rewrite HARD RULE, update examples |
| `app/domains/assistant/services/assistant/actor_agent.rb` | Add note that trusted writes are pre-approved |
| `spec/domains/assistant/tools/create_customer_spec.rb` | Add `trusted?` metadata test |
| `spec/domains/assistant/tools/queue_customer_spec.rb` | Add `trusted?` metadata test |
| `spec/domains/assistant/tools/start_queued_session_spec.rb` | Add `trusted?` metadata test |
| `spec/domains/assistant/tools/add_item_to_order_spec.rb` | Add `trusted?` metadata test |
| `spec/domains/assistant/tools/finish_session_spec.rb` | Add `trusted? = false` metadata test |
| `spec/domains/assistant/tools/update_customer_spec.rb` | Add `trusted? = false` metadata test |
| `spec/domains/assistant/tool_registry_spec.rb` | Add catalog type tests (`"auto"` label) |
| `spec/domains/assistant/services/assistant/orchestrator_spec.rb` | Update broken compute_allowed_writes tests; add trusted bypass tests |
| `spec/domains/assistant/orchestrator_flows_spec.rb` | Add e2e trusted write flow |
| `spec/cassettes/features/assistant/v3_queue_trusted.yml` | New VCR cassette |

---

### Task 1: `trusted?` on tool classes + ToolRegistry catalog

**Files:**
- Modify: `app/domains/assistant/services/assistant/tools/create_customer.rb`
- Modify: `app/domains/assistant/services/assistant/tools/queue_customer.rb`
- Modify: `app/domains/assistant/services/assistant/tools/start_queued_session.rb`
- Modify: `app/domains/assistant/services/assistant/tools/add_item_to_order.rb`
- Modify: `app/domains/assistant/services/assistant/tools/finish_session.rb`
- Modify: `app/domains/assistant/services/assistant/tools/update_customer.rb`
- Modify: `app/domains/assistant/services/assistant/tool_registry.rb`
- Modify: `spec/domains/assistant/tools/create_customer_spec.rb`
- Modify: `spec/domains/assistant/tools/queue_customer_spec.rb`
- Modify: `spec/domains/assistant/tools/start_queued_session_spec.rb`
- Modify: `spec/domains/assistant/tools/add_item_to_order_spec.rb`
- Modify: `spec/domains/assistant/tools/finish_session_spec.rb`
- Modify: `spec/domains/assistant/tools/update_customer_spec.rb`
- Modify: `spec/domains/assistant/tool_registry_spec.rb`

- [ ] **Step 1: Add `trusted?` metadata tests to tool specs**

In each of the six write tool specs, add a `trusted?` line inside the existing `describe "metadata"` block. The four trusted tools assert `true`; the two non-trusted assert `false`.

`spec/domains/assistant/tools/create_customer_spec.rb`:
```ruby
describe "metadata" do
  it { expect(described_class.read?).to be false }
  it { expect(described_class.write?).to be true }
  it { expect(described_class.trusted?).to be true }   # add this
  it { expect(described_class < RubyLLM::Tool).to be true }
end
```

`spec/domains/assistant/tools/queue_customer_spec.rb`:
```ruby
describe "metadata" do
  it { expect(described_class.read?).to be false }
  it { expect(described_class.write?).to be true }
  it { expect(described_class.trusted?).to be true }   # add this
  it { expect(described_class < RubyLLM::Tool).to be true }
end
```

`spec/domains/assistant/tools/start_queued_session_spec.rb`:
```ruby
describe "metadata" do
  it { expect(described_class.read?).to be false }
  it { expect(described_class.write?).to be true }
  it { expect(described_class.trusted?).to be true }   # add this
  it { expect(described_class < RubyLLM::Tool).to be true }
end
```

`spec/domains/assistant/tools/add_item_to_order_spec.rb`:
```ruby
describe "metadata" do
  it { expect(described_class.read?).to be false }
  it { expect(described_class.write?).to be true }
  it { expect(described_class.trusted?).to be true }   # add this
  it { expect(described_class < RubyLLM::Tool).to be true }
end
```

`spec/domains/assistant/tools/finish_session_spec.rb`:
```ruby
describe "metadata" do
  it { expect(described_class.read?).to be false }
  it { expect(described_class.write?).to be true }
  it { expect(described_class.trusted?).to be false }  # add this
  it { expect(described_class < RubyLLM::Tool).to be true }
end
```

`spec/domains/assistant/tools/update_customer_spec.rb`:
```ruby
describe "metadata" do
  it { expect(described_class.read?).to be false }
  it { expect(described_class.write?).to be true }
  it { expect(described_class.trusted?).to be false }  # add this
  it { expect(described_class < RubyLLM::Tool).to be true }
end
```

- [ ] **Step 2: Add ToolRegistry catalog tests**

Add a `describe ".tools"` block at the bottom of `spec/domains/assistant/tool_registry_spec.rb` (before the final `end`):

```ruby
describe ".tools" do
  it "labels trusted write tools as 'auto'" do
    auto_tools = described_class.tools.select { |_name, type, _desc| type == "auto" }
    auto_names = auto_tools.map(&:first).to_set
    expect(auto_names).to include("create_customer", "queue_customer",
                                  "start_queued_session", "add_item_to_order")
  end

  it "labels non-trusted write tools as 'write'" do
    write_tools = described_class.tools.select { |_name, type, _desc| type == "write" }
    write_names = write_tools.map(&:first).to_set
    expect(write_names).to include("finish_session", "update_customer")
    expect(write_names).not_to include("create_customer", "queue_customer",
                                       "start_queued_session", "add_item_to_order")
  end

  it "sorts read tools before auto before write" do
    types = described_class.tools.map { |_name, type, _desc| type }
    read_last  = types.rindex("read")  || -1
    auto_first = types.index("auto")   || types.size
    auto_last  = types.rindex("auto")  || -1
    write_first = types.index("write") || types.size
    expect(read_last).to be < auto_first
    expect(auto_last).to be < write_first
  end
end
```

- [ ] **Step 3: Run the new tests to confirm they fail**

```bash
with-rvm bin/rspec spec/domains/assistant/tools/create_customer_spec.rb \
                   spec/domains/assistant/tools/queue_customer_spec.rb \
                   spec/domains/assistant/tools/start_queued_session_spec.rb \
                   spec/domains/assistant/tools/add_item_to_order_spec.rb \
                   spec/domains/assistant/tools/finish_session_spec.rb \
                   spec/domains/assistant/tools/update_customer_spec.rb \
                   spec/domains/assistant/tool_registry_spec.rb
```

Expected: failures on `trusted?` (undefined method) and catalog type tests.

- [ ] **Step 4: Add `trusted?` to the six write tool classes**

`app/domains/assistant/services/assistant/tools/create_customer.rb` — add after `write?`, and update description:
```ruby
description "Create a new customer."   # remove "ALWAYS confirm with the user before calling."
# ...
def self.read?    = false
def self.write?   = true
def self.trusted? = true
```

`app/domains/assistant/services/assistant/tools/queue_customer.rb`:
```ruby
def self.read?    = false
def self.write?   = true
def self.trusted? = true
```

`app/domains/assistant/services/assistant/tools/start_queued_session.rb`:
```ruby
def self.read?    = false
def self.write?   = true
def self.trusted? = true
```

`app/domains/assistant/services/assistant/tools/add_item_to_order.rb`:
```ruby
def self.read?    = false
def self.write?   = true
def self.trusted? = true
```

`app/domains/assistant/services/assistant/tools/finish_session.rb`:
```ruby
def self.read?    = false
def self.write?   = true
def self.trusted? = false
```

`app/domains/assistant/services/assistant/tools/update_customer.rb`:
```ruby
def self.read?    = false
def self.write?   = true
def self.trusted? = false
```

- [ ] **Step 5: Update `ToolRegistry#tools` to emit `"auto"` and sort correctly**

In `app/domains/assistant/services/assistant/tool_registry.rb`, replace the `tools` method:

```ruby
def tools
  TOOL_CLASSES
    .map do |sym, klass|
      type = if klass.read?
               "read"
             elsif klass.trusted?
               "auto"
             else
               "write"
             end
      [sym.to_s, type, klass.description.to_s]
    end
    .sort_by! { |_name, type, _desc| %w[read auto write].index(type) }
end
```

- [ ] **Step 6: Run the tests again — all should pass**

```bash
with-rvm bin/rspec spec/domains/assistant/tools/create_customer_spec.rb \
                   spec/domains/assistant/tools/queue_customer_spec.rb \
                   spec/domains/assistant/tools/start_queued_session_spec.rb \
                   spec/domains/assistant/tools/add_item_to_order_spec.rb \
                   spec/domains/assistant/tools/finish_session_spec.rb \
                   spec/domains/assistant/tools/update_customer_spec.rb \
                   spec/domains/assistant/tool_registry_spec.rb
```

Expected: all pass, 0 failures.

- [ ] **Step 7: Commit**

```bash
git add app/domains/assistant/services/assistant/tools/create_customer.rb \
        app/domains/assistant/services/assistant/tools/queue_customer.rb \
        app/domains/assistant/services/assistant/tools/start_queued_session.rb \
        app/domains/assistant/services/assistant/tools/add_item_to_order.rb \
        app/domains/assistant/services/assistant/tools/finish_session.rb \
        app/domains/assistant/services/assistant/tools/update_customer.rb \
        app/domains/assistant/services/assistant/tool_registry.rb \
        spec/domains/assistant/tools/create_customer_spec.rb \
        spec/domains/assistant/tools/queue_customer_spec.rb \
        spec/domains/assistant/tools/start_queued_session_spec.rb \
        spec/domains/assistant/tools/add_item_to_order_spec.rb \
        spec/domains/assistant/tools/finish_session_spec.rb \
        spec/domains/assistant/tools/update_customer_spec.rb \
        spec/domains/assistant/tool_registry_spec.rb
git commit -m "feat: add trusted? to write tools and surface auto type in ToolRegistry catalog"
```

---

### Task 2: Orchestrator — `compute_allowed_writes` + `route_dispatch`

**Files:**
- Modify: `app/domains/assistant/services/assistant/orchestrator.rb`
- Modify: `spec/domains/assistant/services/assistant/orchestrator_spec.rb`

- [ ] **Step 1: Update the existing `compute_allowed_writes` tests**

The current spec has two tests that will break because `queue_customer` and `start_queued_session` are now trusted and will pass through without a gate. Replace those two tests and add a new one.

In `spec/domains/assistant/services/assistant/orchestrator_spec.rb`, replace the full `describe "#compute_allowed_writes"` block with:

```ruby
describe "#compute_allowed_writes" do
  subject(:orchestrator) { described_class.new }

  let(:queue_class)     { Assistant::Tools::QueueCustomer }
  let(:start_class)     { Assistant::Tools::StartQueuedSession }
  let(:finish_class)    { Assistant::Tools::FinishSession }
  let(:update_class)    { Assistant::Tools::UpdateCustomer }
  let(:find_customer)   { Assistant::Tools::FindCustomer }

  it "returns named writes when both invariants hold (gate open + prior confirmation)" do
    result = orchestrator.send(
      :compute_allowed_writes,
      named: %w[finish_session find_customer],
      category: :session_ops,
      gate: :open,
      prior_status: "confirmation"
    )

    expect(result).to include(finish_class, find_customer)
  end

  it "passes trusted writes through regardless of gate or prior_status" do
    result = orchestrator.send(
      :compute_allowed_writes,
      named: %w[queue_customer start_queued_session find_customer],
      category: :session_ops,
      gate: :closed,
      prior_status: nil
    )

    expect(result).to include(find_customer, queue_class, start_class)
  end

  it "strips non-trusted writes when prior_status is not confirmation" do
    result = orchestrator.send(
      :compute_allowed_writes,
      named: %w[finish_session find_customer],
      category: :session_ops,
      gate: :open,
      prior_status: nil
    )

    expect(result).to include(find_customer)
    expect(result).not_to include(finish_class)
  end

  it "strips non-trusted writes when gate is closed" do
    result = orchestrator.send(
      :compute_allowed_writes,
      named: %w[finish_session find_customer],
      category: :session_ops,
      gate: :closed,
      prior_status: "confirmation"
    )

    expect(result).to include(find_customer)
    expect(result).not_to include(finish_class)
  end

  it "filters tools not in the category whitelist" do
    result = orchestrator.send(
      :compute_allowed_writes,
      named: %w[finish_session count_walk_ins_today],
      category: :customer_ops,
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

  it "tolerates nil entries inside named by skipping them" do
    result = orchestrator.send(
      :compute_allowed_writes,
      named: [nil, "queue_customer", nil],
      category: :session_ops,
      gate: :open,
      prior_status: "confirmation"
    )

    expect(result).to include(queue_class)
  end
end
```

- [ ] **Step 2: Run the spec to confirm it fails**

```bash
with-rvm bin/rspec spec/domains/assistant/services/assistant/orchestrator_spec.rb
```

Expected: failures on the "passes trusted writes" test and the updated non-trusted tests.

- [ ] **Step 3: Update `compute_allowed_writes` in the Orchestrator**

In `app/domains/assistant/services/assistant/orchestrator.rb`, change line 180:

```ruby
# Before:
return named_set.reject(&:write?) unless prior_status == "confirmation" && gate == :open

# After:
return named_set.reject { |klass| klass.write? && !klass.trusted? } unless prior_status == "confirmation" && gate == :open
```

- [ ] **Step 4: Add the `"auto"` case to `route_dispatch`**

In `app/domains/assistant/services/assistant/orchestrator.rb`, update `route_dispatch`:

```ruby
def route_dispatch(chat:, category:, gate:, prior_status:, parsed:, chat_dispatch:)
  case parsed.status
  when "done"
    run_actor(
      chat: chat,
      category: category,
      gate: gate,
      prior_status: prior_status,
      parsed: parsed,
      chat_dispatch: chat_dispatch
    )
  when "auto"
    chat.add_message(role: :assistant, content: parsed.confirmation_message)
    run_actor(
      chat: chat,
      category: category,
      gate: gate,
      prior_status: prior_status,
      parsed: parsed,
      chat_dispatch: chat_dispatch
    )
  when "confirmation", "pending"
    chat.add_message(role: :assistant, content: parsed.confirmation_message)
  else
    chat.add_message(role: :assistant, content: PARSE_FAILURE_REPLY)
  end
end
```

- [ ] **Step 5: Run the orchestrator spec — all should pass**

```bash
with-rvm bin/rspec spec/domains/assistant/services/assistant/orchestrator_spec.rb
```

Expected: all pass, 0 failures.

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/orchestrator.rb \
        spec/domains/assistant/services/assistant/orchestrator_spec.rb
git commit -m "feat: orchestrator allows trusted writes without confirmation gate"
```

---

### Task 3: DispatchAgent prompt — teach `"auto"` status

**Files:**
- Modify: `app/domains/assistant/services/assistant/dispatch_agent.rb`

No tests for raw prompt text — correctness is verified by the e2e cassette in Task 5.

- [ ] **Step 1: Update the structured output schema description**

In `dispatch_agent.rb`, change the `schema` block:

```ruby
schema do
  string :status, description: "status: pending, confirmation, auto, done"
  string :prompt, description: "LLM Prompt for ActorAgent"
  string :confirmation_message, description: "User-facing message shown to staff"
  array :tool_names,
    of: :string,
    description: "Tool names ActorAgent should be allowed to call (e.g. ['queue_customer','start_queued_session'])"
end
```

- [ ] **Step 2: Rewrite the HARD RULE section in the instructions heredoc**

Replace the section from `## HARD RULE — write tools require a separate confirmation turn` through `Read-only requests (no write tools in tool_names) skip this rule — emit status = "done" immediately.` with:

```
## Auto-execute vs confirmation rules

Tools in the catalog have three types:
  - read  — gather information. Use status "done" immediately. No confirmation needed.
  - auto  — trusted write. Use status "auto" with a brief present-tense announcement
             as confirmation_message (e.g. "Queuing Maria for Dr. Santos...").
             Executes immediately — no staff confirmation required.
  - write — sensitive write. Requires explicit staff confirmation. Follow the two-turn
             protocol below.

Auto tools (status "auto", no confirmation): create_customer, queue_customer,
  start_queued_session, add_item_to_order.

Write tools (status "confirmation" required): update_customer, finish_session.

If tool_names contains ONLY auto and/or read tools:
  → Set status = "auto"
  → Set confirmation_message to a brief present-tense announcement of what is about
     to happen (1–2 sentences, active voice, e.g. "Queuing Maria for Dr. Santos...").
     Do NOT end with "Confirm? (yes/no)".
  → Fill in prompt and tool_names as normal.

If tool_names contains ANY write tool (update_customer or finish_session):
  → Follow the two-turn protocol:
    Turn N:   Set status = "confirmation". Set confirmation_message to a short narration
              of what is about to happen, ALWAYS ending with "Confirm? (yes/no)".
              Leave prompt empty.
    Turn N+1: If staff is affirmative → set status = "done" with prompt and tool_names.
              If negative or unclear → set status = "pending" and ask for clarification.

NEVER emit status = "done" with a write tool on the same turn the request first arrives.
```

- [ ] **Step 3: Update the output schema status meanings**

Replace the `Status meanings:` block with:

```
Status meanings:
  "pending"      — you need more information from the staff.
                   Set confirmation_message to your clarifying question. Leave prompt empty.
  "confirmation" — the action requires a write tool (update_customer or finish_session).
                   Set confirmation_message to a short narration ending in "Confirm? (yes/no)".
                   Leave prompt empty.
  "auto"         — all required tools are auto-execute (create_customer, queue_customer,
                   start_queued_session, add_item_to_order). Set confirmation_message to a
                   brief present-tense announcement (e.g. "Queuing Maria for Dr. Santos...").
                   Fill in prompt and tool_names as normal. No "Confirm?" needed.
  "done"         — read-only request or staff confirmed a write tool.
                   Set prompt to the full ActorAgent instruction. Leave confirmation_message empty.
```

- [ ] **Step 4: Update "What requires confirmation" section**

Replace the section `## What requires confirmation` with:

```
## What requires confirmation

Write tools (status "confirmation" required before "done"):
  update_customer, finish_session

Auto tools (status "auto", no confirmation needed):
  create_customer, queue_customer, start_queued_session, add_item_to_order

Read tools (status "done", no confirmation needed):
  find_*, list_*, count_*, orders_summary_today
```

- [ ] **Step 5: Update "Queue-only requests" section**

Replace the `## Queue-only requests` section with:

```
## Queue-only requests (verb "queue", no "start" / "session")

When staff says "queue <name>" or "add <name> to the queue" WITHOUT asking to start a
session, queue_customer alone is enough. provider_code and service_codes are OPTIONAL —
do not ask for them.

queue_customer is an auto tool — emit status "auto" immediately with:
  - confirmation_message: a brief announcement e.g. "Queuing Carl (C-XYZ) for the next
    available provider..." or "Queuing Carl (C-XYZ) for Carman (P9N1Q)..." if provider named.
  - tool_names: ["queue_customer"]
  - prompt: instruction to call queue_customer with just the customer_code (and optionally
    provider_code if staff named one, service_codes if staff named one).

Do NOT use status "confirmation" for queue-only requests. Do NOT ask "Confirm? (yes/no)".
```

- [ ] **Step 6: Update the examples**

Replace EXAMPLE 2 and EXAMPLE 3 with:

```
EXAMPLE 2 — auto tool: queue-only request:
Input: "queue Carl" — Carl found: C-AAA1.
Output:
{
  "status": "auto",
  "confirmation_message": "Queuing Carl (C-AAA1) for the next available provider...",
  "tool_names": ["queue_customer"],
  "prompt": "Queue customer C-AAA1. Call queue_customer(customer_code=\"C-AAA1\"). No provider required."
}

EXAMPLE 2b — write tool: staff wants to update a customer's name (still gated):
All lookups resolved: Maria → C-BBB2. Staff: "change Maria's name to Maria Santos".
Output:
{
  "status": "confirmation",
  "confirmation_message": "I'll update Maria's (C-BBB2) full name to Maria Santos. Confirm? (yes/no)",
  "prompt": "",
  "tool_names": []
}

EXAMPLE 3 — staff confirmed a write tool (update_customer):
Prior turn was "confirmation". Staff replied "yes".
Output:
{
  "status": "done",
  "confirmation_message": "",
  "tool_names": ["update_customer"],
  "prompt": "Staff confirmed. Call update_customer(customer_code=\"C-BBB2\", full_name=\"Maria Santos\"). Do not ask for confirmation again."
}

EXAMPLE 3b — auto tool chain: full session start (new walk-in):
All lookups resolved: Carl → C-AAA1, Carman → P9N1Q, haircut → SVC-HRCT, not currently queued.
Output:
{
  "status": "auto",
  "confirmation_message": "Starting a session for Carl (C-AAA1) — Haircut with Carman (P9N1Q)...",
  "tool_names": ["queue_customer", "start_queued_session"],
  "prompt": "Execute in order:\n1. queue_customer(customer_code=\"C-AAA1\", provider_code=\"P9N1Q\")\n2. start_queued_session(event_code=<event_code from step 1>, provider_code=\"P9N1Q\", service_codes=[\"SVC-HRCT\"])\nqueue_customer does NOT accept service_codes. No confirmation needed — auto tools."
}
```

- [ ] **Step 7: Update the two-step session chain section**

In `## Session start rules`, update rule 7 to reflect that both tools are now auto:

```
7. Two-step session chain — when the provider is free and the customer is not already
   queued, both tools are auto — emit status "auto" (NOT "confirmation") with:
     confirmation_message: brief announcement, e.g. "Starting a Haircut session for
       Carl (C-AAA1) with Carman (P9N1Q)..."
     tool_names: ["queue_customer", "start_queued_session"]
     prompt: instruction to call both tools in order:
       (1) queue_customer(customer_code, provider_code)            # NO service_codes here
       (2) start_queued_session(event_code=<event_code from step 1>, provider_code, service_codes)
```

- [ ] **Step 8: Commit**

```bash
git add app/domains/assistant/services/assistant/dispatch_agent.rb
git commit -m "feat: dispatch agent teaches auto status for trusted write tools"
```

---

### Task 4: ActorAgent prompt — note on trusted writes

**Files:**
- Modify: `app/domains/assistant/services/assistant/actor_agent.rb`

- [ ] **Step 1: Add a note about `auto` dispatch in the ActorAgent prompt**

In `actor_agent.rb`, append to the `## Hard constraints` section (after the existing bullet list):

```
- When your task arrives via an "auto" dispatch, the write tools it specifies are
  pre-approved — do NOT re-confirm or announce what you are about to do. Execute the
  tools and narrate the result only.
```

- [ ] **Step 2: Commit**

```bash
git add app/domains/assistant/services/assistant/actor_agent.rb
git commit -m "feat: actor agent note on auto-dispatch pre-approval"
```

---

### Task 5: e2e cassette — trusted write fires in one turn

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`
- Create: `spec/cassettes/features/assistant/v3_queue_trusted.yml` (recorded by VCR)

- [ ] **Step 1: Write the e2e test**

At the bottom of `spec/domains/assistant/orchestrator_flows_spec.rb` (before the final `end`), add a new describe block:

```ruby
describe "Queue customer — trusted write, no confirmation turn" do
  let!(:maria) { create(:customer_record, name: "Maria Trusted") }

  it "adds two assistant messages in one turn: announcement then result",
    vcr: {
      cassette_name: "features/assistant/v3_queue_trusted",
      match_requests_on: %i[method uri]
    } do
    messages_before = chat.reload.assistant_messages.where(role: "assistant").count

    Assistant::Orchestrator.call(chat: chat, message: "queue Maria Trusted")

    messages = chat.reload.assistant_messages.where(role: "assistant").order(:created_at).last(2)
    expect(chat.reload.assistant_messages.where(role: "assistant").count).to eq(messages_before + 2)

    announcement = messages.first.content
    result       = messages.last.content

    expect(announcement).to match(/maria|queuing/i)
    expect(result).to match(/queue|position/i)
    expect(Calendar::Event.where(customer: maria).count).to eq(1)
    expect(Assistant::SessionStore.pending?(chat.reload)).to be false
  end
end
```

- [ ] **Step 2: Record the VCR cassette**

```bash
RERECORD_CASSETTES=1 with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb \
  --tag ~type:llm_chat -e "Queue customer — trusted write"
```

Wait for it to complete. The LLM must emit `"auto"` status with `queue_customer` in `tool_names`. If the cassette records but the assertion fails (e.g., only one message instead of two), verify the DispatchAgent emitted `"auto"` by inspecting the cassette YAML — look for `"status": "auto"` in the response body. If the LLM emitted `"confirmation"` instead, the prompt changes in Task 3 need review.

- [ ] **Step 3: Run the full orchestrator_flows_spec to verify no regressions**

```bash
with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: all examples pass, 0 failures.

- [ ] **Step 4: Run rubocop on changed files**

```bash
with-rvm bundle exec rubocop \
  app/domains/assistant/services/assistant/tools/create_customer.rb \
  app/domains/assistant/services/assistant/tools/queue_customer.rb \
  app/domains/assistant/services/assistant/tools/start_queued_session.rb \
  app/domains/assistant/services/assistant/tools/add_item_to_order.rb \
  app/domains/assistant/services/assistant/tools/finish_session.rb \
  app/domains/assistant/services/assistant/tools/update_customer.rb \
  app/domains/assistant/services/assistant/tool_registry.rb \
  app/domains/assistant/services/assistant/orchestrator.rb \
  app/domains/assistant/services/assistant/dispatch_agent.rb \
  app/domains/assistant/services/assistant/actor_agent.rb
```

Fix any offenses before committing.

- [ ] **Step 5: Commit**

```bash
git add spec/domains/assistant/orchestrator_flows_spec.rb \
        spec/cassettes/features/assistant/v3_queue_trusted.yml
git commit -m "test: e2e cassette — trusted queue_customer fires in one turn without confirmation"
```
