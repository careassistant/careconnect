# Care Connect v3 — Orchestrator + Agents-as-Tools Design

**Date:** 2026-05-20
**Branch:** `care-connect-v3-agent`
**Status:** Design — POC scope, customer ops + walk-in session

---

## Summary

v3 replaces v2's task-scoped state-machine architecture with an **LLM-driven orchestrator + atomic tools** model, inspired by OpenClaude's `QueryEngine`-as-loop pattern. The orchestrator runs a DeepSeek tool-use loop with a dynamically-assembled system prompt; the v2 agent state machines disappear and are replaced by ~9 stateless tool classes. A regex-anchored confirm gate enforces "no write without user yes" at the orchestrator level.

**Scope of this POC:** customer ops (create, update, find) + walk-in flows (find provider/service, queue, start/finish session). Orders, invoices, planner, and the Overview dashboard are deliberately out of scope for the POC and return in later phases.

**v2 removal:** v2 is ripped out entirely on this branch. The other v2 features (`add_order`, `remove_order`, `issue_invoice`, multi-intent Planner, Overview) are not available during the POC and come back in v3 Phase 2+.

---

## Motivation

v2's bounded state machines (`:resolving → :confirming → :done`) were built when LLM tool-use was untrusted. With DeepSeek's native function-calling and a small custom safety wrapper (regex confirm gate), the LLM can drive the conversation directly — asking for missing fields, summarizing proposed actions, chaining read calls — without the agent-class overhead.

The "real-assistant feel" comes from letting the LLM compose. v2 has nine hand-written agent classes and a TASK_MAP; v3 has nine pure-function tool classes and a 30-line orchestrator loop.

---

## Architecture

```
ChatAskJob (GoodJob)
     │
     ▼
Assistant::Orchestrator
     │
     ├── 1. Build conversation history from Chat messages
     ├── 2. Assistant::CategoryClassifier (Mistral Small)
     │        → :customer_ops | :session_ops | :multi | :out_of_scope
     ├── 3. Assistant::ConfirmGate.evaluate(chat, message) → :open | :closed
     ├── 4. Short-circuit branches (no LLM call):
     │        • :out_of_scope        → fixed refusal text
     │        • negative + pending   → "Okay, cancelled."
     ├── 5. Instantiate Assistant::OrchestratorAgent (a RubyLLM::Agent)
     │        with inputs(category, gate, pending_summary).
     │        Agent re-evaluates `instructions do...end` and `tools do...end`
     │        per turn, slicing tool list via ToolRegistry.
     ├── 6. agent.ask(message)
     │        ruby_llm drives the DeepSeek tool-use loop internally:
     │          ├── LLM emits tool_use blocks
     │          ├── Tool classes execute, return structured hashes
     │          ├── ruby_llm feeds results back, repeats until done
     │          └── LLM emits final text response
     ├── 7. SessionStore: set or clear pending_action based on response
     └── 8. Assistant::Broadcaster pushes reply to ChatChannel
```

**Module list:**

| Module | Responsibility |
|---|---|
| `Assistant::Orchestrator` | Plain Ruby service. Turn driver: classify → eval gate → instantiate agent → ask → post-process → broadcast. |
| `Assistant::OrchestratorAgent` | `RubyLLM::Agent` subclass. Declarative LLM config (model, instructions block, tools block, inputs). ruby_llm drives the DeepSeek tool-use loop. |
| `Assistant::CategoryClassifier` | Mistral Small classification into 4 categories. Structured output. |
| `Assistant::ConfirmGate` | Regex-anchored gate logic. Returns `:open`/`:closed`, plus `confirmation_request?`, `negative?`, `affirmative?`. |
| `Assistant::PromptBuilder` | Hosts `BASE_PROMPT`, `CONFIRMED_NUDGE`, `OUT_OF_SCOPE_REPLY` constants. Referenced by `OrchestratorAgent`'s `instructions` block. |
| `Assistant::ToolRegistry` | Maps category → tool classes. Filters by gate. Called from `OrchestratorAgent`'s `tools` block. |
| `Assistant::SessionStore` | Read/write `ai_session.pending_action`. The only writer. |
| `Assistant::Broadcaster` | Pushes assistant message → ChatChannel. (Renamed from `Assistant::AI::Broadcaster`.) |
| `Assistant::Tools::FindCustomer` | Read tool. `RubyLLM::Tool` subclass + class-level `read?`/`write?`. |
| `Assistant::Tools::CreateCustomer` | Write tool. |
| `Assistant::Tools::UpdateCustomer` | Write tool. |
| `Assistant::Tools::FindProvider` | Read tool. (Provider — not Practitioner.) |
| `Assistant::Tools::FindService` | Read tool. |
| `Assistant::Tools::ListQueue` | Read tool. |
| `Assistant::Tools::QueueCustomer` | Write tool. |
| `Assistant::Tools::StartWalkInSession` | Write tool. |
| `Assistant::Tools::FinishSession` | Write tool. |

---

## Key shifts from v2

| v2 | v3 |
|---|---|
| `Assistant::AI::Router` dispatching by intent symbol | `Assistant::Orchestrator` driving an LLM tool-use loop |
| `Assistant::AI::IntentClassifier` (9 specific intents) | `Assistant::CategoryClassifier` (4 categories) |
| `TASK_MAP` + 9 state-machine agents | 9 atomic tool classes, no state machines |
| `Assistant::AI::Planner` + `PlannerDecomposer` for multi-intent | LLM chains tool calls natively in one turn |
| `Assistant::BaseAgent.affirmative?` regex inside each agent | `Assistant::ConfirmGate` at orchestrator level |
| Mistral Small for classification + extraction + decomposition | Mistral Small for classifier; DeepSeek for orchestrator tool-use |
| `Assistant::AI::*` namespace | `Assistant::*` (flatter) |
| `ai_session` stores `active_agent`, `agent_state`, `active_plan` | `ai_session` stores only `pending_action` (one-turn-sticky) |
| Tool execution = Ruby dispatch table (`ToolExecutor.run(action, params)`) | Tool execution = LLM function-calling protocol |

---

## Data flow — three representative turns

### Read-only ("find John")

```
Turn 1 — user: "find John"
  ConfirmGate.evaluate  → :closed
  CategoryClassifier    → :customer_ops
  Tools loaded          → [find_customer]            (writes excluded, gate closed)
  DeepSeek loop:
    LLM → tool_use: find_customer(query: "John")
    Tool returns: { matches: [{id: 42, code: "C-XYZ", full_name: "John Smith", phone: "555-1234"}] }
    LLM → "Found John Smith (C-XYZ, 555-1234)."
  SessionStore: no pending stored
```

### Single write with confirmation ("add John 555-1234")

```
Turn 1 — user: "add John 555-1234"
  Gate → :closed
  Classifier → :customer_ops
  Tools loaded → [find_customer]                     (writes excluded)
  LLM → "I'll create customer John (555-1234). Confirm? (yes/no)"
  SessionStore.set_pending(summary: "...", category: "customer_ops")

Turn 2 — user: "yes"
  Gate evaluates: prior pending + bare affirmative → :open
  Tools loaded → [find_customer, create_customer, update_customer]
  LLM (has conversation in context) → tool_use:
    create_customer(full_name: "John", phone: "555-1234")
  Tool returns: { code: "C-XYZ", summary: "Created John Smith" }
  LLM → "Done — John created as C-XYZ."
  SessionStore.clear_pending
```

### Multi-tool chain ("walk-in John with Alice for haircut")

```
Turn 1 — user: "walk-in John with Alice for haircut"
  Gate → :closed
  Classifier → :session_ops
  Tools loaded → [find_customer, find_provider, find_service, list_queue]  (reads)
  DeepSeek loop (one turn, multiple tool_use blocks):
    LLM → find_customer(query: "John")   → {id: 42, code: "C-XYZ", ...}
    LLM → find_provider(query: "Alice")  → {id: 7, code: "P-ABC", ...}
    LLM → find_service(query: "haircut") → {code: "HAIRCUT", ...}
    LLM → "Starting walk-in: John with Alice for haircut. Confirm? (yes/no)"
  SessionStore.set_pending(...)

Turn 2 — user: "yes"
  Gate → :open
  Tools loaded → all 7 session_ops tools
  LLM (sees prior IDs in history) → tool_use:
    start_walk_in_session(customer_id: 42, provider_id: 7, service_codes: ["HAIRCUT"])
  Tool returns: { event_id: 101, event_code: "S-DEF", order_code: "O-GHI" }
  LLM → "Walk-in started — session S-DEF."
  SessionStore.clear_pending
```

**Invariants:**
- Gate filters tool **schemas**, not just execution — write tools physically don't appear in the LLM's tool list when gate is `:closed`.
- Conversation history is the source of truth — the LLM remembers customer/provider IDs from earlier turns via the ruby_llm-managed `assistant_messages` log.
- One Orchestrator call = one full DeepSeek tool-use loop. The loop continues internally until the LLM returns a text response with no further tool_use.
- Classifier always runs, even on confirmation turns ("yes") — keeps the category stable.

---

## ConfirmGate — mechanics

### Constants

```ruby
module Assistant
  module ConfirmGate
    AFFIRMATIVE     = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i.freeze
    NEGATIVE        = /\A\s*(no|n|cancel|stop|wait|don't|huwag|hindi)\s*[.!]?\s*\z/i.freeze
    CONFIRM_REQUEST = /\b(confirm\??|yes\/no|y\/n|proceed\??|shall i|should i)\b/i.freeze
  end
end
```

Regex is anchored to the whole user message (`\A ... \z`). Messages like "yes and queue Bob" or "no, create Jane instead" do **not** match — they're treated as fresh requests, dropping any pending state.

### Evaluation algorithm

```ruby
def self.evaluate(chat, user_message)
  return :closed unless chat.ai_session["pending_action"].present?
  return :closed unless user_message.match?(AFFIRMATIVE)
  :open
end
```

Three lines. Open only when (a) prior turn set pending and (b) latest user message is bare affirmative.

### Pending lifecycle

```
End of Turn N (orchestrator post-LLM):
  if LLM's text matches CONFIRM_REQUEST && no write tool fired this turn
    SessionStore.set_pending(summary: <llm_text>.truncate(200), category: <classifier_output>)
  else
    SessionStore.clear_pending

Start of Turn N+1:
  if user message matches NEGATIVE && pending exists
    SessionStore.clear_pending
    short-circuit: broadcast "Okay, cancelled."
    no LLM call
  elsif user message matches AFFIRMATIVE && pending exists
    gate = :open  (write tools unlocked for this turn)
  else
    pending will be cleared at end of this turn (fresh-request flow)
```

`pending_action` is **one-turn-sticky** — never persists across a non-affirmative user message.

### Edge case handling

| Scenario | Behavior |
|---|---|
| "no" / "cancel" | clear pending, short-circuit reply "Okay, cancelled." (no LLM call) |
| "no, actually create Jane" | `NEGATIVE` regex requires whole-message match → doesn't match → fresh request flow, pending cleared |
| "yes" with no pending | gate stays `:closed`, fresh classifier run, LLM responds conversationally |
| LLM emits write tool when gate `:closed` | Impossible — the `tools do...end` block returned only reads, so ruby_llm never advertises the write tool to the LLM. If the LLM hallucinates the name, ruby_llm's tool-dispatch surfaces an unknown-tool error back to the model. |
| LLM doesn't ask for confirm but text contains "confirm" coincidentally | Pending set defensively. One-turn-stickiness ensures it clears immediately if next user message isn't affirmative. |

---

## Tool inventory

Nine tools total. Each is a class under `Assistant::Tools::*`. Read tools always loaded for their category; write tools loaded only when `ConfirmGate` is `:open`.

### Category → tool loading

| Category | Tools loaded (gate-permitting) |
|---|---|
| `:customer_ops` | find_customer, create_customer, update_customer |
| `:session_ops` | find_customer, find_provider, find_service, list_queue, queue_customer, start_walk_in_session, finish_session |
| `:multi` | all 9 |
| `:out_of_scope` | none (orchestrator short-circuits before LLM call) |

### Read tools

**`find_customer`** (read)
```
Description: "Look up customers by name, code, or phone. Returns up to 5 matches."
Params:
  query: string (required) — name fragment, code (C-XYZ), or phone digits
Returns:
  { matches: [{ id, code, full_name, phone, visits_count, last_visit_at }],
    truncated: bool }
Errors:
  { error: "no_matches", suggestion: "Try a wider search or check spelling" }
```

**`find_provider`** (read)
```
Description: "Look up providers by name or code. Returns availability status."
Params:
  query: string (required)
Returns:
  { matches: [{ id, code, full_name, currently_busy, next_free_at }] }
Errors:
  { error: "no_matches" }
```

**`find_service`** (read)
```
Description: "Look up bookable services by name. Returns price + duration."
Params:
  query: string (required)
Returns:
  { matches: [{ code, name, duration_minutes, price_cents, currency }] }
Errors:
  { error: "no_matches" }
```

**`list_queue`** (read)
```
Description: "List customers currently waiting in queue with wait times."
Params: none
Returns:
  { queue: [{ customer_code, customer_name, waiting_minutes, services, queued_at }],
    total_waiting: int }
```

### Write tools

**`create_customer`** (write)
```
Description: "Create a new customer. ALWAYS confirm with the user before calling."
Params:
  full_name: string (required)
  phone:     string (optional)
  email:     string (optional)
Returns:
  { id, code, summary: "Created John Smith (C-XYZ)" }
Errors:
  { error: "duplicate", existing: { code, full_name, phone } }
  { error: "invalid_phone" }
```

**`update_customer`** (write)
```
Description: "Update an existing customer's fields. ALWAYS confirm with the user."
Params:
  customer_id: int (required, from find_customer)
  full_name:   string (optional)
  phone:       string (optional)
  email:       string (optional)
Returns:
  { id, code, changed_fields: [string], summary: "Updated John's phone to 555-1234" }
Errors:
  { error: "not_found" }
  { error: "no_changes" }
```

**`queue_customer`** (write)
```
Description: "Add a customer to the waiting queue."
Params:
  customer_id:   int (required)
  service_codes: [string] (optional)
Returns:
  { customer_code, queue_position, summary: "John queued at position 3" }
Errors:
  { error: "already_queued", queue_position: int }
```

**`start_walk_in_session`** (write)
```
Description: "Start an in-progress walk-in session: assigns customer to provider,
              creates the Calendar event, opens the Commerce order with the services."
Params:
  customer_id:   int (required)
  provider_id:   int (required)
  service_codes: [string] (required, ≥1)
Returns:
  { event_id, event_code, order_code, summary: "Walk-in started: John with Alice (haircut)" }
Errors:
  { error: "provider_busy", current_event_code: string }
  { error: "service_unavailable", codes: [string] }
```

**`finish_session`** (write)
```
Description: "Mark an in-progress session as completed and close its order."
Params:
  event_id: int (required)
Returns:
  { event_code, order_code, total_cents, summary: "Session S-ABC finished, order O-XYZ closed" }
Errors:
  { error: "not_in_session", current_status: string }
```

### Tool class shape

Tools are `RubyLLM::Tool` subclasses (ruby_llm 1.14.1 supplies the base). We add two class-level helpers (`read?`, `write?`) used by `ToolRegistry` for gate filtering and by `Orchestrator#write_tool_fired?` for pending-action lifecycle:

```ruby
class Assistant::Tools::FindCustomer < RubyLLM::Tool
  description "Look up customers by name, code, or phone. Returns up to 5 matches."
  param :query, type: :string, required: true,
                desc: "name fragment, code (C-XYZ), or phone digits"

  def self.read?  ; true  ; end
  def self.write? ; false ; end

  def execute(query:)
    # ... ActiveRecord lookup, return structured hash
  end
end
```

No custom `Assistant::Tools::Base` — ruby_llm's `RubyLLM::Tool` is the base. Concrete tools backed by existing AR models — `Customer::Record`, `Provider::Profile`, `Calendar::Event`, `Commerce::Order`, `Service::Record`. No new models.

### `read?`/`write?` convention

Each tool class declares `read?` and `write?` (mutually exclusive). The convention lives outside `RubyLLM::Tool` (which doesn't know about read/write semantics). If we ever forget to declare these on a new tool, `ToolRegistry.for` raises on the missing method — easy to catch in spec.

---

## System prompt assembly

### `BASE_PROMPT` (stable across turns — cache-friendly)

```ruby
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
```

**No today's date.** **No organization name.** All tools timestamp server-side; the LLM never emits date args. Org context is implicit via the Apartment tenant.

### `CONFIRMED_NUDGE` (appended when gate is `:open`)

```ruby
CONFIRMED_NUDGE = <<~TEXT.freeze

  The user just confirmed the previous action: %<summary>s
  Execute it now using the appropriate write tool. Do not ask again.
TEXT
```

This is an explicit nudge to prevent the LLM from re-asking for confirmation when writes are unlocked. The summary is the LLM's own prior text (truncated to 200 chars) — self-consistent with what the user agreed to.

### Caching consequence

System prompt has only two variants per category:
- `BASE_PROMPT` alone (gate `:closed`) — fully cacheable across all turns
- `BASE_PROMPT + CONFIRMED_NUDGE(<summary>)` (gate `:open`) — varies per turn

Dominant cost path (read tools, gate `:closed`) is fully cache-friendly.

### CategoryClassifier prompt

```ruby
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
```

Structured output via `RubyLLM::Schema` (enum of the 4 category symbols).

---

## SessionStore — persistence

### `ai_session` JSONB shape

```ruby
# Idle
chat.ai_session = {}

# Pending confirm (set at end of turn, cleared on next non-affirmative)
chat.ai_session = {
  "pending_action" => {
    "summary"   => "Walk-in John+Alice/haircut",
    "category"  => "session_ops",
    "set_at"    => "2026-05-20T14:23:00Z"
  }
}
```

That's the entire schema. No `active_agent`, no `agent_state`, no `active_plan`.

### Module

```ruby
module Assistant
  module SessionStore
    def self.pending?(chat)
      chat.ai_session["pending_action"].present?
    end

    def self.set_pending(chat, summary:, category:)
      chat.update!(
        ai_session: chat.ai_session.merge(
          "pending_action" => {
            "summary"  => summary.to_s.truncate(200),
            "category" => category.to_s,
            "set_at"   => Time.current.iso8601
          }
        )
      )
    end

    def self.clear_pending(chat)
      return unless pending?(chat)
      chat.update!(ai_session: chat.ai_session.except("pending_action"))
    end
  end
end
```

`SessionStore` is the only writer of `ai_session`.

### Conversation history — handled by ruby_llm

`Assistant::Chat` uses ruby_llm's `chat_model` DSL — messages persist in `assistant_messages` table with roles: `user`, `assistant` (with optional `tool_calls`), `tool` (with `tool_call_id`). The orchestrator does **not** maintain its own message store.

### Multi-tenant

`Assistant::Chat` is a tenant model (lives in the org's PostgreSQL schema via `ros-apartment`). `ai_session` and `assistant_messages` are tenant-scoped automatically. Orchestrator runs inside `organization.switch { ... }` from `ChatAskJob`.

### Audit story

| Layer | Mechanism | What's captured |
|---|---|---|
| User intent | `assistant_messages.role = :user` | Literal staff message |
| LLM decision | `assistant_messages.role = :assistant` + `tool_calls` JSONB | Which tools the LLM chose + args |
| Tool result | `assistant_messages.role = :tool` + `content` | Result hash fed back to LLM |
| Domain mutation | `audited` + `public_activity` on AR models | DB-level changes |
| Confirm decisions | `ai_session.pending_action` set/clear timing | Implicit in message log |

No new audit code — existing ruby_llm message log + AR-level audit gems cover everything.

---

## OrchestratorAgent — `RubyLLM::Agent` driving the tool-use loop

v2's `IntentClassifier::ChatAgent` already uses `RubyLLM::Agent`, and `Assistant::Chat` is wired with `acts_as_chat` + an `agent` column. v3 leans on that: the DeepSeek tool-use loop, history threading, and tool execution are all handled by `RubyLLM::Agent` + `Assistant::Chat#to_llm`. We do **not** hand-roll a loop.

Two classes split the work:

| Class | Role |
|---|---|
| `Assistant::OrchestratorAgent < RubyLLM::Agent` | Declarative LLM config: model, instructions, tools. Class-level DSL. |
| `Assistant::Orchestrator` | Plain Ruby service: classify → eval gate → instantiate agent → ask → post-process. |

### OrchestratorAgent (declarative)

```ruby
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

- The `instructions` and `tools` blocks are re-evaluated each time `OrchestratorAgent.new(chat:, ...)` is called (ruby_llm Agent does this in `apply_configuration`, see ruby_llm 1.14.1 agent.rb:164). Per-turn dynamic prompt + tool slicing falls out for free.
- `inputs :category, :gate, :pending_summary` declares the runtime context — accessible as method calls inside the blocks (ruby_llm Agent agent.rb:312-314).
- `chat_model "Assistant::Chat"` binds this agent to the AR-backed chat model — the same model v2 already uses with `acts_as_chat`.

### Orchestrator (turn driver)

```ruby
module Assistant
  class Orchestrator
    OUT_OF_SCOPE_REPLY = PromptBuilder::OUT_OF_SCOPE_REPLY
    NEGATIVE_REPLY     = "Okay, cancelled."

    def self.call(chat:, message:)
      new.call(chat: chat, message: message)
    end

    def call(chat:, message:)
      # 1. Negative short-circuit (no LLM call)
      if ConfirmGate.negative?(message) && SessionStore.pending?(chat)
        SessionStore.clear_pending(chat)
        Broadcaster.push(chat, NEGATIVE_REPLY)
        return
      end

      # 2. Classify (Mistral)
      category = CategoryClassifier.classify(message)

      # 3. Out-of-scope short-circuit (no DeepSeek call)
      if category == :out_of_scope
        SessionStore.clear_pending(chat)
        Broadcaster.push(chat, OUT_OF_SCOPE_REPLY)
        return
      end

      # 4. Evaluate gate
      gate    = ConfirmGate.evaluate(chat, message)
      pending = chat.ai_session.dig("pending_action", "summary")

      # 5. Instantiate agent — instructions + tools blocks evaluated here
      agent = OrchestratorAgent.new(
        chat: chat,
        category: category, gate: gate, pending_summary: pending,
        persist_instructions: false       # runtime-only — don't bake into chat record
      )

      # 6. Ask — ruby_llm drives the full tool-use loop internally
      response = agent.ask(message)

      # 7. Post-process: set or clear pending based on what happened
      update_pending(chat: chat, response: response, category: category)

      # 8. Broadcast (response.content is the assistant text)
      Broadcaster.push(chat, response.content)
    end

    private

    def update_pending(chat:, response:, category:)
      if write_tool_fired?(response)
        SessionStore.clear_pending(chat)
      elsif ConfirmGate.confirmation_request?(response.content)
        SessionStore.set_pending(chat,
          summary: response.content.to_s.truncate(200),
          category: category)
      else
        SessionStore.clear_pending(chat)
      end
    end

    def write_tool_fired?(response)
      response.tool_calls.any? do |tc|
        tool_class = ToolRegistry::TOOL_CLASSES[tc.name.to_sym]
        tool_class&.write?
      end
    end
  end
end
```

### What ruby_llm gives us for free

| Concern | Handled by |
|---|---|
| Tool-use loop (LLM emits tool_use → run tool → feed back → repeat) | ruby_llm `Chat#ask` |
| Tool schema serialization for the model | `RubyLLM::Tool` subclasses + ruby_llm |
| Persisting `user`, `assistant`, `tool` role messages | `acts_as_chat` on `Assistant::Chat` (`assistant_messages` table) |
| Threading conversation history into prompt | `Assistant::Chat#order_messages_for_llm` (already exists — sliding window + summary injection) |
| Tool call audit (`tool_calls` JSONB) | `acts_as_chat` (`Assistant::ToolCall` records) |
| Per-turn dynamic instructions | Agent's `instructions do ... end` block + `persist_instructions: false` |
| Per-turn dynamic tools | Agent's `tools do ... end` block |

### Tools (`RubyLLM::Tool` subclasses)

Each tool from Section 4 becomes a `RubyLLM::Tool` subclass. ruby_llm reads the tool's `description`, `param` DSL, and `execute` method, and handles schema → LLM exchange:

```ruby
class Assistant::Tools::FindCustomer < RubyLLM::Tool
  description "Look up customers by name, code, or phone. Returns up to 5 matches."
  param :query, type: :string, required: true,
                desc: "name fragment, code (C-XYZ), or phone digits"

  def self.read?  ; true  ; end
  def self.write? ; false ; end

  def execute(query:)
    records = Customer::Record.search(query).limit(5)
    return { error: "no_matches", suggestion: "Try a wider search or check spelling" } if records.empty?
    { matches:   records.map { |c| payload(c) },
      truncated: Customer::Record.search(query).limit(6).size > 5 }
  end

  private

  def payload(customer)
    { id: customer.id, code: customer.code, full_name: customer.full_name,
      phone: customer.contacts.number&.value,
      visits_count: customer.visits_count,
      last_visit_at: customer.last_visit_at&.iso8601 }
  end
end
```

The `read?`/`write?` class methods are our own addition (not from ruby_llm) — used by `ToolRegistry` to filter by gate and by `Orchestrator#write_tool_fired?` to decide pending-action lifecycle.

### Guarantees (mostly inherited from ruby_llm)

1. **Gate enforcement** — `tools do ... end` block returns the gate-filtered set; ruby_llm never sees the disallowed tools, the LLM cannot emit them. If the LLM hallucinates a name, ruby_llm's tool-dispatch surfaces it as an unknown-tool error fed back to the model.
2. **Tool exceptions** — ruby_llm catches tool exceptions and surfaces them to the model as tool results (verify exact format during impl). Worst case we wrap each tool's `execute` in a rescue.
3. **Iteration bound** — ruby_llm has an internal `max_steps`/`tool_iterations` setting (need to verify default + how to override). If default is too high, we set it via `OrchestratorAgent.params(max_steps: 10)` (ruby_llm Agent supports `params`).
4. **Audit log** — `acts_as_chat` persists every turn into `assistant_messages` + `Assistant::ToolCall`. No bespoke logging needed.

### ruby_llm specifics to verify (Task 1 spike during implementation)

- DeepSeek provider config — does `model "deepseek-v4-pro"` resolve, or do we need to register the provider/endpoint? (v2 only uses Mistral via ruby_llm; DeepSeek may need a config block.)
- Default iteration cap on `chat.ask` when tools are involved — what is it, and how to override?
- Whether `tools do ... end` block evaluation accepts the runtime context (`category`, `gate`) — verify with a smoke spec.
- `persist_instructions: false` semantics — confirm it uses `with_runtime_instructions` and the chat record's stored `instructions` is left untouched.
- `agent.ask(message).tool_calls` shape — confirm `.name` and how to map to `ToolRegistry::TOOL_CLASSES`.
- Tool-execution exception handling — does ruby_llm wrap or propagate? If propagate, we add rescue inside each tool's `execute`.

Spike spec lives at `spec/domains/assistant/orchestrator_agent_smoke_spec.rb` — runs one DeepSeek turn with one tool, asserts the response shape.

### Why two classes (`OrchestratorAgent` + `Orchestrator`)

- `OrchestratorAgent` is declarative — what the LLM is, what it knows, what it can do. Pure config.
- `Orchestrator` is procedural — classify, gate, instantiate, ask, post-process, broadcast.

Mixing them puts the classifier call and SessionStore writes inside the Agent class, which (a) makes the Agent hard to test in isolation and (b) couples LLM declaration to chat-lifecycle concerns. Keeping them separate matches the rest of the module split.

---

## Testing strategy

### Test layers

| Layer | Spec dir | LLM? | Cassettes? |
|---|---|---|---|
| Tool unit specs (×9) | `spec/domains/assistant/tools/` | No | No |
| `ConfirmGate` | `spec/domains/assistant/confirm_gate_spec.rb` | No | No |
| `SessionStore` | `spec/domains/assistant/session_store_spec.rb` | No | No |
| `ToolRegistry` | `spec/domains/assistant/tool_registry_spec.rb` | No | No |
| `CategoryClassifier` | `spec/domains/assistant/category_classifier_spec.rb` | Yes (Mistral) | Yes |
| `OrchestratorAgent` smoke | `spec/domains/assistant/orchestrator_agent_smoke_spec.rb` | Yes (DeepSeek) | Yes |
| `Orchestrator` (full integration) | `spec/domains/assistant/orchestrator_spec.rb` | Yes (both) | Yes |
| End-to-end chat flows | `spec/features/assistant/v3_*.rb` | Yes (both) | Yes |

### Approach (per `rspec-patterns` skill)

- Real `Customer::Record` / `Provider::Profile` / `Calendar::Event` via factories. No model mocks.
- Multi-tenant assumed (`acme-test-01` active by default in `spec/support/database_cleaner.rb`).
- Tag `:mistral` and `:deepseek` for selective cassette re-record:
  ```
  RERECORD_CASSETTES=1 bundle exec rspec --tag mistral
  RERECORD_CASSETTES=1 bundle exec rspec --tag deepseek
  ```

### Coverage matrix (the punch list)

| Concern | Where covered |
|---|---|
| Each tool happy path | 9 tool specs |
| Each tool error path | 9 tool specs |
| `read?`/`write?` metadata | Tool specs |
| Regex anchoring | `ConfirmGate` spec |
| One-turn-sticky pending | `SessionStore` + `Orchestrator` specs |
| Category → tool mapping | `ToolRegistry` spec |
| Gate-based tool filtering | `ToolRegistry` spec |
| Instructions block selects BASE vs BASE+NUDGE | `OrchestratorAgent` smoke spec |
| Tools block returns gate-filtered set | `OrchestratorAgent` smoke spec + `ToolRegistry` spec |
| Each category classified correctly | `CategoryClassifier` spec (10+ examples) |
| Classifier failure → out_of_scope | `CategoryClassifier` spec |
| Single-tool turn through ruby_llm | `OrchestratorAgent` smoke spec |
| Multi-tool chained turn through ruby_llm | `OrchestratorAgent` smoke spec |
| Tool iteration cap (ruby_llm + our override if needed) | `OrchestratorAgent` smoke spec |
| Confirm flow end-to-end | `Orchestrator` spec |
| Walk-in chained end-to-end | `Orchestrator` spec |
| Out-of-scope short-circuit (no DeepSeek call) | `Orchestrator` spec |
| Negative short-circuit (no LLM call) | `Orchestrator` spec |
| Multi-tenant scoping | Implicit via DatabaseCleaner / `acme-test-01` |

### Cassette directory layout

```
spec/cassettes/assistant/
├── category_classifier/
│   ├── customer_ops_*.yml
│   ├── session_ops_*.yml
│   ├── multi_*.yml
│   └── out_of_scope_*.yml
├── orchestrator_agent/
│   ├── find_customer_single.yml
│   ├── walk_in_chain_reads.yml
│   └── ...
└── orchestrator/
    ├── create_customer_confirm.yml
    ├── walk_in_session_flow.yml
    └── out_of_scope.yml
```

### Not tested in POC

- Streaming (orchestrator is sync request/response)
- Concurrent turns on the same chat
- Cross-org cassettes (all specs run in one tenant)
- Long-running rate-limit retries (ruby_llm defaults sufficient)

---

## Deletion list — v2 sunset on this branch

### Files deleted

```
app/domains/assistant/ai_agents/                        # entire v2 namespace
├── assistant/ai/router.rb
├── assistant/ai/intent_classifier.rb
├── assistant/ai/field_extractor.rb
├── assistant/ai/planner.rb
├── assistant/ai/planner_decomposer.rb
├── assistant/ai/session_store.rb
├── assistant/ai/broadcaster.rb
├── assistant/ai/tool_executor.rb
├── assistant/ai/out_of_scope.rb
├── assistant/ai/overview.rb
├── assistant/ai/order_editor.rb
└── assistant/ai/agents/
    ├── create_customer_agent.rb
    ├── update_customer_agent.rb
    ├── find_customer_agent.rb
    ├── queue_customer_agent.rb
    ├── walk_in_session_agent.rb
    ├── finish_session_agent.rb
    ├── add_order_agent.rb
    ├── remove_order_agent.rb
    └── issue_invoice_agent.rb

app/domains/assistant/
├── base_agent.rb
└── needs_clarification.rb
```

### Specs deleted

```
spec/domains/assistant/ai_agents/                # entire v2 spec tree
spec/cassettes/assistant/ai/                     # v2 cassettes
spec/support/llm_chat.rb                         # v2 conversation helper
```

### Files moved / renamed (kept, not deleted)

| v2 path | v3 path | Constant rename |
|---|---|---|
| `app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb` | `app/domains/assistant/session_orchestrator.rb` | `Assistant::AI::SessionOrchestrator` → `Assistant::SessionOrchestrator` |

`SessionOrchestrator.start(customer:, provider:, services:)` is the transactional create-event + create-order + attach-attendees helper. Reused by v3's `StartWalkInSession` tool. Logic unchanged; just relocated and renamed.

### Files modified

| File | Change |
|---|---|
| `app/jobs/assistant/chat_ask_job.rb` | Replace `Assistant::AI::Router.new(...).call` with `Assistant::Orchestrator.call(chat:, message:)` |
| `app/models/assistant/chat.rb` | Verify no v2-specific helpers (`active_agent` references). Strip if present. |
| `config/initializers/ruby_llm.rb` | Register DeepSeek as OpenAI-compatible provider (endpoint `https://api.deepseek.com/v1`, `ENV["DEEPSEEK_API_KEY"]`). New file. |
| `app/domains/assistant/ARCHITECTURE.md` | Full rewrite for v3 |
| `CLAUDE.md` | Rewrite "AI Agents" section to describe v3 |
| `docs/adr/0013-task-scoped-agent-architecture.md` | Either supersede with new `0014-llm-orchestrator-architecture.md` or amend with "Superseded by 0014" header |

### Database

- **`ai_session` JSONB column unchanged** — same schema, simpler shape.
- **No migrations.** Stale v2-shape `ai_session` data is inert (v3 `SessionStore.pending?` only reads the `pending_action` key).

### Stays (v2 plumbing v3 reuses)

- `Assistant::Chat` model (ruby_llm-backed messages, multi-tenant boundary)
- `Assistant::ChatAskJob` (entry point — only its body changes)
- `Translation` and `ToStringAttributes` concerns (tools may use them)
- Existing AR models (`Customer::Record`, `Provider::Profile`, `Calendar::Event`, `Commerce::Order`, `Service::Record`)
- `Audited` + `PublicActivity` integration on AR models
- `Conversation::*` (Facebook Messenger flows — different webhook path)

### Lost capabilities during POC (return in later phases)

- `add_order` / `remove_order` / `issue_invoice` (Commerce edits + invoicing)
- v2 multi-intent Planner UX (single-confirm-for-multiple-intents — v3 confirms each write individually)
- `:overview` daily dashboard
- v2's `FieldExtractor` for partial-input intents like "update phone to 555"

These are explicit POC gaps. v3 Phase 2 adds order/invoice tools. v3 Phase 3 adds overview tool and possibly a plan-mode.

### Risk / rollback

- Entire change lands on `care-connect-v3-agent`. `master` and other branches stay on v2.
- No DB schema changes → trivial rollback (merge `master` over branch, or abandon branch).
- No production deploy until branch is fully greenlit.

---

## Noteworthy design choices

These are the calls where reasonable engineers might pick differently:

1. **`CONFIRMED_NUDGE` injection.** Explicitly tells the LLM "user said yes, execute now." Without it, DeepSeek sometimes re-asks even when writes are unlocked (confirm-loop hell). Trade-off: if `pending_action.summary` drifts, the LLM might execute the wrong thing — mitigated by one-turn-stickiness + the summary always being the LLM's own prior text.

1. **Regex confirmation, not LLM-judged.** Same call as v2. Auditable, deterministic, locale-aware (covers `oo`/`sige`/`hindi`/`huwag`). Loses fuzzy phrasing like "go ahead and do it" — accepted trade-off.

1. **Pre-classifier filters tool schemas.** Two LLM calls per turn instead of one. Reasoning: keeps each prompt focused (cache-friendly, smaller token cost per call) and prevents the orchestrator from being tempted by irrelevant tools. Alternative (always-load-all) was rejected because it scales poorly past 10 tools.

1. **Flat orchestrator, no recursion.** v3 POC does not spawn sub-agents. The interface is designed so a tool *could* later return "delegate to sub-orchestrator" without rewriting — but recursion isn't built. Pure complexity savings for POC.

1. **Two LLM providers (Mistral + DeepSeek).** Adds operational complexity (two API keys, two cassette types) but each provider is right for its job: Mistral Small is cheapest for a one-shot classification, DeepSeek is strong-at-tool-use and cheap for orchestration.

1. **Atomic tools, no state machines.** Biggest philosophical shift. The LLM handles "ask for missing fields" and "summarize and confirm" in natural conversation. v2's `:resolving → :confirming → :done` is gone. Trusts the model more.

---

## Open items for the implementation plan

1. **DeepSeek provider registration.** ruby_llm 1.14.1 doesn't ship DeepSeek as a built-in provider. Add `config/initializers/ruby_llm.rb` that registers DeepSeek as an OpenAI-compatible provider (endpoint `https://api.deepseek.com/v1`, `ENV["DEEPSEEK_API_KEY"]`). Model name used throughout v3: `"deepseek-v4-pro"`. The Task 1 spike validates the registration + a single tool call end-to-end.

1. **Search via `VectorEmbedding#hybrid_search`** (resolves the FindCustomer/FindProvider/FindService search question). `Customer::Record`, `Provider::Profile`, and `Catalog::Service` all `include VectorEmbedding`. The concern exposes `hybrid_search(query, match:, tolerance: 0.15, limit: 20)` as a class-level scope (RRF-blended BM25 + pgvector). v3's read tools call `hybrid_search` directly — no need for custom search scopes. Match columns are tool-specific (e.g. `find_customer` matches `["full_name", "phone"]`, `find_provider` matches `["full_name"]`, `find_service` matches `["name"]`).

   Example (`FindCustomer#execute`):
   ```ruby
   records = Customer::Record.hybrid_search(query, match: ["full_name", "phone"], limit: 5)
   ```

2. **`Provider::Profile` availability fields** — `currently_busy` and `next_free_at` derived from `Calendar::Event` joins. Verify the join syntax during impl (likely `provider.calendar_events.in_session.exists?` for busy + `provider.calendar_events.upcoming.minimum(:starts_at)` for next-free).

1. **`Calendar::Event` walk-in session orchestration — reuse v2's `SessionOrchestrator`, renamed properly.** Move `app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb` → `app/domains/assistant/session_orchestrator.rb`. Constant rename `Assistant::AI::SessionOrchestrator` → `Assistant::SessionOrchestrator`. The `StartWalkInSession` tool's `execute` is a thin wrapper that calls `Assistant::SessionOrchestrator.start(customer:, provider:, services:)` for the transactional create-event + create-order + attach-attendees work. Same applies to `OrderEditor` if needed in later phases — pattern: move out of `Assistant::AI::*` namespace, keep transactional logic.

1. **Re-instantiation safety — resolved by the Task 1 spike.** The risk: calling `OrchestratorAgent.new(chat: same_chat, ...)` per turn could leak state across turns if (a) `chat_record.to_llm` caches the `RubyLLM::Chat` on the AR record, (b) `with_tools(*list)` appends rather than replaces, or (c) `with_runtime_instructions` layers rather than swaps. ruby_llm 1.14.1's `apply_tools` (agent.rb:192-195) is a one-liner with no reset, so the safety depends entirely on downstream behavior — not visible from the Agent class alone.

   **Plan:** the Task 1 spike adds two assertions on top of the DeepSeek smoke test:
   - Two consecutive `OrchestratorAgent.new(chat: same_chat, ...)` calls with **different** `gate` values produce different effective tool lists per turn (no merge, no duplicates).
   - The chat record's persisted `system` message is unchanged after a `persist_instructions: false` call.

   **Fallback if spike fails:** swap `OrchestratorAgent.new(chat: chat_record, ...)` for `OrchestratorAgent.find(chat_record.id, **inputs)` in `Orchestrator#call`. `Agent.find` (agent.rb:118-126) reloads the AR record from DB, forcing a fresh `to_llm`. One-line change, negligible extra DB query cost (Rails-level cache hits). No structural impact on the rest of v3.

   **Last resort (don't pre-engineer for):** bypass `acts_as_chat#to_llm` entirely, use plain `RubyLLM.chat(model: "deepseek-v4-pro")` per turn and manually thread message history. Loses message-persistence ergonomics — only worth it if A and B both fail.

---

## See also

- v2 architecture (being removed): `app/domains/assistant/ARCHITECTURE.md`
- v2 design spec: `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md`
- OpenClaude reference architecture: `docs/OPEN_CLAUDE_ARCHITECTURE.md`
- ADR 0013 (task-scoped architecture, to be superseded): `docs/adr/0013-task-scoped-agent-architecture.md`
