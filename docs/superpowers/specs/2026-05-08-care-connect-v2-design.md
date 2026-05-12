# Care Connect v2 — Task-Scoped Agentic Architecture (Design)

**Date:** 2026-05-08
**Status:** Draft (awaiting review)
**Source PRD:** `/Users/qen/Downloads/care_connect_prd.md` (v1.2)
**Supersedes:** `docs/prd/plan_execute_multi_agent.md`

---

## Problem

`Assistant::ChatAI` (v1) routes user messages through five domain-scoped sub-agents (`Calendar`, `Customer`, `Commerce`, `Provider`, `Conversational`). One user intent — "start a haircut session for Juan to John" — requires the supervisor to coordinate four sub-agents, each adding LLM calls, context drift, and confirmation ambiguity. The PRD (v1.2) proposes replacing this with a task-scoped architecture: one sub-agent per intent, deterministic Ruby state machines, regex-based confirmation, and a thin routing layer.

This spec adapts that PRD to the existing codebase — keeping current model names, the existing AR-backed conversation store, the existing `ChatAskJob` ingress, and the embedding-based `IntentRouter` — and lands it as a parallel `Assistant::AI::*` namespace behind an organization-level feature flag.

## Decisions locked in brainstorming

1. **Greenfield rewrite under `Assistant::AI::*`**, parallel to v1, no rip-and-replace.
2. **v2 sub-agents inherit a new `Assistant::BaseAgent`** — a plain Ruby state machine, *not* a `RubyLLM::Agent`. The existing v1 `Assistant::BaseAgent` (RubyLLM-based) is renamed to `Assistant::ChatBaseAgent` in Phase 0 to free up the name.
3. **Session state is DB-backed** on `Assistant::Chat` via a new `ai_session` JSONB column.
4. **Existing model names are preserved** — `Customer::Record`, `Provider::Profile`, `Calendar::Event`, `Commerce::Order`, `Commerce::OrderItem`, `Commerce::Invoice`, `Catalog::Service`. The PRD's `Staff::Member` / `Fulfillment::Job` / `Scheduling::WalkInQueue` are aliases-in-prose only — no new tables.
5. **Ingress is feature-flagged inside `ChatAskJob`** (per organization). Facebook Messenger webhooks stay on v1.
6. **Classification uses the existing embedding fast-path with the new LLM `IntentClassifier` as fallback.** Embedding centroids are recomputed against v2 intent labels in a later phase.
7. **Full PRD scope** — all 9 task agents plus the multi-intent Planner.
8. **`plan_execute_multi_agent.md` is superseded** — no `ExecutionPlan` AR model, no `PlanExecutorJob`. The Planner is inline, in-process, persisting only via `ai_session`.
9. **State-machine style: pure Ruby with `case` dispatch** (Approach A from brainstorming). No state-machine gem, no DSL.

## Architecture

### Layered model

```
ChatAskJob (existing GoodJob)
        │
        │  feature flag: organization.care_connect_v2?
        ├───────────────────────────────────────────────┐
        ▼                                               ▼
   v1 path (today)                            v2 path (Assistant::AI)
   IntentRouter → ChatAI                      Assistant::AI::Router
   → SubAgentTools                                    │
                                       ┌──────────────┼──────────────┐
                                       ▼              ▼              ▼
                            (resume mid-plan)  (resume mid-agent)  (fresh)
                              Planner.resume   active_agent.advance  IntentRouter
                                                                       │
                                                          embedding fast-path
                                                          → fallback to LLM IntentClassifier
                                                                       │
                                                       ┌───────────────┴────────────┐
                                                       ▼                            ▼
                                                  single intent                multi intent
                                                  TASK_MAP[intent].advance     Planner.plan
                                                                                    │
                                                                          tasks = decompose
                                                                          surface plan summary
                                                                                    │
                                                       ┌────────────────────────────┘
                                                       ▼
                                               Sub-Agent (state machine)
                                                  :resolving → :confirming → :done
                                                       │
                                                       ▼
                                          Assistant::AI::ToolExecutor.run(action, params)
                                                       │
                                          ActiveRecord on existing models
                                                       │
                                                       ▼
                                          Assistant::Message (role: :assistant) + ChatChannel broadcast
```

### Layer responsibilities

| Layer | Allowed | Forbidden |
|---|---|---|
| `Assistant::AI::Router` | `IntentRouter`, `IntentClassifier`, `TASK_MAP` lookup, session read/write | Tool calls, ActiveRecord writes, output formatting |
| `Assistant::AI::Agents::*` | Field extraction (LLM via `FieldExtractor`), state transitions, regex confirmation | Direct ActiveRecord writes |
| `Assistant::AI::FieldExtractor` | LLM `with_tool` call returning structured args | Anything else |
| `Assistant::AI::ToolExecutor` | ActiveRecord operations on existing models | LLM calls, broadcasting, session writes |
| `Assistant::AI::Planner` | Decompose, sequence tasks, single confirmation | Direct AR writes |

These boundaries are enforced by code review (and by the layout — there are no AR model imports in agents, no `RubyLLM` in `ToolExecutor`).

## Ingress, feature flag, session state

### Feature flag

Per-organization opt-in. Prefer using the existing `Organization#settings` JSONB if present; otherwise add a column.

```ruby
def care_connect_v2? = settings.fetch("care_connect_v2", false)
```

`ChatAskJob#perform` branches once at the top:

```ruby
def perform(chat_id:, ...)
  chat = Assistant::Chat.find(chat_id)
  if chat.account.organization.care_connect_v2?
    Assistant::AI::Router.new(chat).route(user_message)
  else
    # existing v1 path — IntentRouter → ChatAI — unchanged
  end
end
```

FB Messenger webhook job is **not modified** in v2.0 — Messenger continues using v1 unconditionally.

### Session state column

```ruby
# Migration
add_column :assistant_chats, :ai_session, :jsonb, default: {}, null: false
add_index  :assistant_chats, :ai_session, using: :gin
```

The `ai_session` shape is exactly one of:

```jsonc
// Idle
{}

// Mid single-intent workflow
{
  "active_agent": "walk_in_session",
  "agent_state": {
    "state": "confirming",
    "collected": { ... },
    "customer": { "id": 17, "code": "C-JDC", "full_name": "Juan Dela Cruz" },
    "provider": { "id": 4,  "full_name": "John Santos" },
    "service":  { "id": 2,  "name": "Haircut", "price": "250.00" }
  }
}

// Mid multi-intent plan
{
  "active_plan": {
    "tasks": [
      { "agent": "queue_customer",  "params": { "customer_name": "Juan" } },
      { "agent": "walk_in_session", "params": { "customer_name": "Maria",
                                                "service_names": ["haircut"],
                                                "provider_name": "John" } }
    ],
    "current": 0,
    "results": [],
    "awaiting_confirm": true,
    "active_agent": null,
    "agent_state":  null
  }
}
```

**Invariants:**
- `active_agent` and `active_plan` are mutually exclusive.
- The Router clears the matching key when the state machine returns `done: true` and no further work remains.
- All writes go through a single `Assistant::AI::SessionStore` helper. No agent or executor touches `chat.update!` directly.
- `ai_session` is wiped along with the chat when `Conversation::RecordArchiveJob` archives — no special cleanup.

### Concurrency & multi-tenancy

`ChatAskJob` already serializes runs per chat via GoodJob's concurrency key. One `ai_session` writer per chat at a time, no optimistic locking needed. The job already wraps work in `organization.switch`, so `Router#route`, agents, and `ToolExecutor` see tenant-scoped models naturally. The Router asserts `Apartment::Tenant.current` matches the chat's organization tenant_name and raises if not — defensive, cheap.

## Sub-agent state machine

### `Assistant::BaseAgent` (v2)

```ruby
# app/domains/assistant/ai_agents/assistant/base_agent.rb
module Assistant
  class BaseAgent
    AFFIRMATIVE = /\A(yes|y|confirm|go ahead|ok|okay|sure|yep|yup|proceed)\b/i.freeze
    NEGATIVE    = /\A(no|n|cancel|stop|change|edit|abort)\b/i.freeze

    def initialize(state = {})
      @state     = (state[:state] || initial_state).to_sym
      @collected = state[:collected] || {}
      restore(state)
    end

    # Single-intent entry. Called by Router on every turn while active.
    def advance(user_message)
      raise NotImplementedError
    end

    # Planner entry. Pre-feeds params; default skips :collecting → :confirming.
    def advance_with_params(params)
      @collected = params.transform_keys(&:to_sym)
      resolve_entities!  # subclass hook — may raise NeedsClarification
      @state = :confirming
      { reply: confirmation_summary, agent_state: serialize }
    end

    def serialize
      { state: @state, collected: @collected }.merge(extra_serialize)
    end

    # Class-method aliases so non-agent callers (Planner, Router) can do
    # confirmation checks without instantiating an abstract BaseAgent.
    def self.affirmative?(msg) = msg.to_s.strip.match?(AFFIRMATIVE)
    def self.negative?(msg)    = msg.to_s.strip.match?(NEGATIVE)

    private

    def initial_state          = :resolving
    def restore(_state)        = nil
    def extra_serialize        = {}
    def resolve_entities!      = nil
    def confirmation_summary   = raise(NotImplementedError)
    def affirmative?(msg)      = self.class.affirmative?(msg)
    def negative?(msg)         = self.class.negative?(msg)
  end

  class NeedsClarification < StandardError
    attr_reader :reply, :agent_state
    def initialize(reply:, agent_state:)
      @reply, @agent_state = reply, agent_state
      super(reply)
    end
  end
end
```

### Return-value protocol

Three shapes only — the Router has zero knowledge of any specific agent:

| Return | Router/Planner action |
|---|---|
| `{ reply:, agent_state: }` | Persist `agent_state`, broadcast `reply`, end turn |
| `{ action:, params:, done: true, summary: }` | Call `ToolExecutor.run(action, params)`; format `summary` + result; clear `active_agent`; end turn |
| `{ reply:, done: true, summary: }` | Broadcast `reply`, clear `active_agent`, end turn (no AR write) |

### Confirmation

Anything not matching `AFFIRMATIVE` is **not** a yes — even mid-confirming. `NEGATIVE` matches an explicit cancel. Everything else falls back to `"I didn't catch that — yes or no?"`. The agent never silently accepts ambiguous input.

## The 9 sub-agents

State machine is `:resolving → :confirming → :done` unless noted. Each row is the entire delta from `BaseAgent`.

### `Agents::CreateCustomerAgent` — `:create_customer`

| Item | Value |
|---|---|
| Extractor | `extract_customer_fields` → `{ full_name, contact_number?, email? }` |
| Resolution | None (always create) |
| Confirmation | `"Create customer Juan Dela Cruz (+639...)? Reply yes."` |
| Action | `:create_customer` → `Customer::Record.create!` |
| Summary | `"Customer Juan Dela Cruz created — code C-JDC."` |

### `Agents::UpdateCustomerAgent` — `:update_customer`

| Item | Value |
|---|---|
| Extractor | `extract_customer_update_fields` → `{ customer_code? OR customer_name, attribute, value }` |
| Resolution | `Customer::Record.find_by(code:)` or `.search(name)`; `NeedsClarification` if 0 or >1 matches |
| Confirmation | `"Update Juan Dela Cruz (C-JDC): contact_number → +639...? Reply yes."` |
| Action | `:update_customer` → `Customer::Record.find_by!(code:).update!` |
| Summary | `"Updated C-JDC: contact_number."` |

### `Agents::FindCustomerAgent` — `:find_customer`

| Item | Value |
|---|---|
| States | `:resolving → :done` (no confirmation) |
| Extractor | `extract_customer_query` → `{ customer_code? OR customer_name OR contact_number }` |
| Resolution | Search; ambiguous → `NeedsClarification`; none → done with "no match" reply |
| Action | `:find_customer` (read-only; may also return `{ reply:, done: true }` directly) |
| Summary | Customer card with code, name, contacts |

### `Agents::QueueCustomerAgent` — `:queue_customer`

| Item | Value |
|---|---|
| Extractor | `extract_queue_fields` → `{ customer_code? OR customer_name, provider_name? }` |
| Resolution | Resolve customer, optionally provider |
| Confirmation | `"Queue Juan Dela Cruz (C-JDC) for John Santos? Reply yes."` |
| Action | `:enqueue_customer` → `Calendar::Event.enqueue!(customer:, provider:)` |
| Summary | `"Juan queued — Q-XYZ at position 3."` |

### `Agents::WalkInSessionAgent` — `:walk_in_session`

| Item | Value |
|---|---|
| Extractor | `extract_session_fields` → `{ customer_name, customer_code?, service_names: [], provider_name }` |
| Resolution | Customer (auto-create at execute time if not found), provider, service(s); ambiguous name → `NeedsClarification` |
| Confirmation | Multi-service aware: `"Customer Juan (C-JDC, new) · Services: Haircut, Hair Color · Provider: John Santos. Reply yes."` |
| Action | `:start_walk_in_session` → transactional via `SessionOrchestrator.start!` |
| Summary | `"Session started — Order #1042, Job in progress."` |

### `Agents::FinishSessionAgent` — `:finish_session`

| Item | Value |
|---|---|
| States | `:resolving → :done` (no confirmation — PRD §11 #3) |
| Extractor | `extract_finish_fields` → `{ session_code? OR customer_code OR queue_id }` |
| Resolution | Resolve active `Calendar::Event` (`in_progress`) |
| Action | `:finish_session` → `SessionOrchestrator.finish!` (event finish + invoice issue) |
| Summary | `"Session finished — Invoice INV-... issued for ₱250.00."` |

### `Agents::AddOrderAgent` — `:add_order`

| Item | Value |
|---|---|
| Extractor | `extract_add_order_fields` → `{ order_id? OR customer_code, item_kind, item_name, quantity }` |
| Resolution | Resolve active order for customer; resolve `Catalog::*` |
| Confirmation | `"Add Hair Color × 1 (₱500.00) to Order #1042? Reply yes."` |
| Action | `:add_order_item` → `OrderEditor.add!` |
| Summary | Updated order total |

### `Agents::RemoveOrderAgent` — `:remove_order`

| Item | Value |
|---|---|
| Extractor | `extract_remove_order_fields` → `{ order_id? OR customer_code, item_name OR item_id }` |
| Resolution | Resolve order; ambiguous match → `NeedsClarification` |
| Confirmation | `"Remove Haircut from Order #1042? Reply yes."` |
| Action | `:remove_order_item` → `OrderEditor.remove!` |
| Summary | Updated order total |

### `Agents::IssueInvoiceAgent` — `:issue_invoice`

| Item | Value |
|---|---|
| Extractor | `extract_invoice_fields` → `{ order_id? OR customer_code }` |
| Resolution | Resolve order in `checking_out` state |
| Confirmation | `"Issue invoice for Order #1042 (Juan, ₱750.00)? Reply yes."` |
| Action | `:issue_invoice` → `Commerce::Invoice.issue_for!(order)` |
| Summary | Invoice number + total |

> **Naming notes:**
> - `Commerce::OrderItem` is the actual model (PRD says "LineItem"; v2 uses existing name).
> - `Calendar::Event` does double duty as both queue entry and active session — v2 reuses it. The exact instance methods (`enqueue!`, `enqueue_and_start!`, `finish!`) are confirmed against current code at implementation-plan time; missing methods are added on the existing model, not on `SessionOrchestrator`.

## Routing — `Assistant::AI::Router`

```ruby
# app/domains/assistant/ai_agents/assistant/ai/router.rb
module Assistant::AI
  class Router
    TASK_MAP = {
      create_customer: Agents::CreateCustomerAgent,
      update_customer: Agents::UpdateCustomerAgent,
      find_customer:   Agents::FindCustomerAgent,
      queue_customer:  Agents::QueueCustomerAgent,
      walk_in_session: Agents::WalkInSessionAgent,
      finish_session:  Agents::FinishSessionAgent,
      add_order:       Agents::AddOrderAgent,
      remove_order:    Agents::RemoveOrderAgent,
      issue_invoice:   Agents::IssueInvoiceAgent
    }.freeze

    def initialize(chat)
      @chat    = chat
      @session = SessionStore.load(chat)
    end

    def route(user_message)
      return Planner.new(@chat).resume(user_message) if @session[:active_plan]
      return resume_active_agent(user_message)       if @session[:active_agent]

      classification = classify(user_message)
      dispatch(classification, user_message)
    end

    private

    def classify(user_message)
      fast = IntentRouter.classify(user_message)
      return fast if fast[:confidence] == :high

      IntentClassifier.classify(user_message)
    end

    def resume_active_agent(user_message)
      agent_class = TASK_MAP.fetch(@session[:active_agent].to_sym)
      result      = agent_class.new(@session[:agent_state]).advance(user_message)
      handle_result(result, agent: @session[:active_agent].to_sym)
    end

    def dispatch(classification, user_message)
      case classification[:intent]
      when :multi
        Planner.new(@chat).plan(user_message, classification[:intents])
      when :out_of_scope
        Broadcaster.assistant(@chat, OutOfScope.respond(user_message))
      else
        agent  = classification[:intent]
        result = TASK_MAP.fetch(agent).new.advance(user_message)
        handle_result(result, agent: agent)
      end
    end

    def handle_result(result, agent:)
      if result[:done] && result[:action]
        outcome = ToolExecutor.run(result[:action], result[:params])
        SessionStore.clear!(@chat, :active_agent)
        Broadcaster.assistant(@chat, format_outcome(result[:summary], outcome))
      elsif result[:done]
        SessionStore.clear!(@chat, :active_agent)
        Broadcaster.assistant(@chat, result[:reply])
      else
        SessionStore.save(@chat, active_agent: agent, agent_state: result[:agent_state])
        Broadcaster.assistant(@chat, result[:reply])
      end
    rescue Assistant::NeedsClarification => e
      SessionStore.save(@chat, active_agent: agent, agent_state: e.agent_state)
      Broadcaster.assistant(@chat, e.reply)
    end
  end
end
```

The Router has zero `if`s about specific intents. Adding a new intent = one `TASK_MAP` line + one agent class + one `ToolExecutor` action.

## Intent classification

### Embedding fast-path (existing `IntentRouter`, retrained)

Phase 1 of rollout: `IntentRouter#classify` returns `confidence: :low` for all v2-flagged orgs — every turn falls through to the LLM `IntentClassifier`. Slower, but unblocks rollout. Phase 7 recomputes centroids from labeled v2 messages so the fast-path actually fires.

### LLM fallback — `Assistant::AI::IntentClassifier`

```ruby
# app/domains/assistant/ai_agents/assistant/ai/intent_classifier.rb
module Assistant::AI
  class IntentClassifier
    INTENTS = %i[
      create_customer update_customer find_customer
      queue_customer  walk_in_session finish_session
      add_order       remove_order    issue_invoice
      out_of_scope
    ].freeze

    SYSTEM_PROMPT = <<~P.freeze
      Classify the user message into one or more intents from this list:
      #{INTENTS.join(' | ')}

      Single intent: return { "intent": "<value>" }
      Multiple intents: return { "intent": "multi", "intents": ["<value>", "<value>"] }
      Out of scope (delete, export, payment capture, etc.): { "intent": "out_of_scope" }

      Respond with JSON only.
    P

    def self.classify(user_message)
      chat = RubyLLM.chat(model: "mistral-small-latest")
      chat.add_message(role: :system, content: SYSTEM_PROMPT)
      response = chat.ask(user_message)
      parse(response.content)
    end

    def self.parse(content)
      data = JSON.parse(content)
      if data["intent"] == "multi"
        { intent: :multi, intents: Array(data["intents"]).map(&:to_sym) & INTENTS }
      else
        intent = data["intent"].to_sym
        { intent: INTENTS.include?(intent) ? intent : :out_of_scope }
      end
    end
  end
end
```

The symbol whitelist means the LLM cannot inject an unknown intent that crashes `TASK_MAP.fetch`.

### Field extractors — `Assistant::AI::FieldExtractor`

One module, one class method per extractor. All use `ruby_llm`'s `with_tool` for structured output.

```ruby
module Assistant::AI
  module FieldExtractor
    SESSION_TOOL = {
      name: "extract_session_fields",
      description: "Extract fields needed to start a service session",
      parameters: {
        type: "object",
        properties: {
          customer_name:  { type: "string" },
          customer_code:  { type: "string" },
          service_names:  { type: "array", items: { type: "string" } },
          provider_name:  { type: "string" }
        }
      }
    }.freeze

    def self.extract_session_fields(user_message)
      chat = RubyLLM.chat(model: "mistral-small-latest")
      chat.with_tool(SESSION_TOOL)
      response = chat.ask("Extract session fields: #{user_message}")
      args = response.tool_calls.first&.arguments || {}
      args.transform_keys(&:to_sym)
    end

    # extract_customer_fields, extract_customer_update_fields, extract_customer_query,
    # extract_queue_fields, extract_finish_fields, extract_add_order_fields,
    # extract_remove_order_fields, extract_invoice_fields — same pattern.
  end
end
```

### LLM call budget per turn

| Turn type | Calls | Models |
|---|---|---|
| Resume mid-agent / mid-plan, deterministic confirm | 0 | — |
| Fresh single-intent (embedding hit) | 1 (extractor) | mistral-small |
| Fresh single-intent (embedding miss) | 2 (classifier + extractor) | mistral-small ×2 |
| Fresh multi-intent | 2 (classifier + planner-decompose) | mistral-small ×2 |

A "yes" to confirm is **zero LLM calls**.

## ToolExecutor

```ruby
# app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb
module Assistant::AI
  class ToolExecutor
    Result = Struct.new(:ok, :payload, :error, keyword_init: true) do
      def ok? = ok == true
    end

    def self.run(action, params)
      new.public_send(action, **params.symbolize_keys)
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => e
      Result.new(ok: false, error: e.message)
    end

    def find_customer(**args)         = Result.new(ok: true, payload: Customer::Record.search(**args))
    def create_customer(**attrs)      = Result.new(ok: true, payload: Customer::Record.create!(attrs))
    def update_customer(code:, **a)   = Result.new(ok: true, payload: Customer::Record.find_by!(code:).tap { _1.update!(a) })
    def enqueue_customer(**args)      = Result.new(ok: true, payload: Calendar::Event.enqueue!(**args))
    def start_walk_in_session(**args) = Result.new(ok: true, payload: SessionOrchestrator.start!(**args))
    def finish_session(**args)        = Result.new(ok: true, payload: SessionOrchestrator.finish!(**args))
    def add_order_item(**args)        = Result.new(ok: true, payload: OrderEditor.add!(**args))
    def remove_order_item(**args)     = Result.new(ok: true, payload: OrderEditor.remove!(**args))
    def issue_invoice(order_id:)      = Result.new(ok: true, payload: Commerce::Invoice.issue_for!(Commerce::Order.find(order_id)))
  end
end
```

**`Result` is a tagged struct.** `ToolExecutor` never raises across the AI boundary — AR exceptions become `Result(ok: false, error:)`. Anything else (programmer errors, system failures) bubbles to `ChatAskJob`/GoodJob/Sentry.

### `SessionOrchestrator`

The two intents that touch multiple namespaces (`start_walk_in_session`, `finish_session`) are factored into a thin orchestrator. Pure Ruby, no AI — reusable from controllers, jobs, the Rails console.

```ruby
# app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb
module Assistant::AI
  class SessionOrchestrator
    def self.start!(customer_id:, provider_id:, service_ids:)
      ActiveRecord::Base.transaction do
        order = Commerce::Order.create!(customer_id:, assignee_id: provider_id)
        service_ids.each do |sid|
          service = Catalog::Service.find(sid)
          order.line_items.create!(kind: :service, item: service, unit_price: service.price)
        end
        event = Calendar::Event.enqueue_and_start!(
          customer_id:, provider_id:, order_id: order.id
        )
        { order: order, event: event }
      end
    end

    def self.finish!(event_id:)
      ActiveRecord::Base.transaction do
        event   = Calendar::Event.find(event_id)
        event.finish!
        invoice = Commerce::Invoice.issue_for!(event.order)
        { event: event, invoice: invoice }
      end
    end
  end
end
```

### `OrderEditor`

Thin wrapper around `order.line_items.create!` / `OrderItem.find.destroy!` returning a structured payload (updated total, item descriptor) so `ToolExecutor` doesn't reach into multiple models per method.

## Planner — multi-intent

Activates only when classification returns `:multi`. Owns three responsibilities:

1. **Decompose** the message into an ordered list of `(agent, params)`.
2. **Surface one confirmation** for the whole plan; abort if user says no.
3. **Sequence** sub-agents — call `advance_with_params` on each, chain when a task returns `done`, pause when an agent raises `NeedsClarification` or returns `{ reply: }`.

```ruby
# app/domains/assistant/ai_agents/assistant/ai/planner.rb
module Assistant::AI
  class Planner
    def initialize(chat)
      @chat    = chat
      @session = SessionStore.load(chat)
    end

    def plan(user_message, intents)
      tasks = PlannerDecomposer.decompose(user_message, intents)
      SessionStore.save(@chat,
        active_plan: { tasks: tasks, current: 0, results: [],
                       awaiting_confirm: true })
      Broadcaster.assistant(@chat, plan_summary(tasks))
    end

    def resume(user_message)
      plan_state = @session[:active_plan]

      if plan_state[:awaiting_confirm]
        return cancel_plan unless Assistant::BaseAgent.affirmative?(user_message)
        plan_state[:awaiting_confirm] = false
        execute_next_task(plan_state)
      elsif plan_state[:active_agent]
        delegate_to_active_task(plan_state, user_message)
      end
    end

    private

    def execute_next_task(plan_state)
      if plan_state[:current] >= plan_state[:tasks].size
        SessionStore.clear!(@chat, :active_plan)
        return Broadcaster.assistant(@chat, plan_complete_summary(plan_state[:results]))
      end

      task   = plan_state[:tasks][plan_state[:current]]
      agent  = Router::TASK_MAP.fetch(task[:agent].to_sym).new
      result = agent.advance_with_params(task[:params])
      handle_task_result(plan_state, task, result)
    rescue Assistant::NeedsClarification => e
      pause_for_input(plan_state, task, e.agent_state, e.reply)
    end

    def delegate_to_active_task(plan_state, user_message)
      agent_class = Router::TASK_MAP.fetch(plan_state[:active_agent].to_sym)
      result      = agent_class.new(plan_state[:agent_state]).advance(user_message)
      task        = plan_state[:tasks][plan_state[:current]]
      handle_task_result(plan_state, task, result)
    end

    def handle_task_result(plan_state, task, result)
      if result[:done] && result[:action]
        outcome = ToolExecutor.run(result[:action], result[:params])
        plan_state[:results] << { task: task[:agent], summary: result[:summary], outcome: outcome }
        plan_state[:current] += 1
        plan_state.delete(:active_agent); plan_state.delete(:agent_state)
        thread_context_forward(plan_state, task, outcome)
        SessionStore.save(@chat, active_plan: plan_state)
        execute_next_task(plan_state)
      else
        pause_for_input(plan_state, task, result[:agent_state], result[:reply])
      end
    end

    def pause_for_input(plan_state, task, agent_state, reply)
      plan_state[:active_agent] = task[:agent]
      plan_state[:agent_state]  = agent_state
      SessionStore.save(@chat, active_plan: plan_state)
      Broadcaster.assistant(@chat, reply)
    end

    def cancel_plan
      SessionStore.clear!(@chat, :active_plan)
      Broadcaster.assistant(@chat, "Plan cancelled. What would you like to do?")
    end

    def thread_context_forward(plan_state, _completed_task, outcome)
      return unless outcome.respond_to?(:ok?) && outcome.ok? && outcome.payload.is_a?(Hash)
      customer = outcome.payload[:customer] || outcome.payload[:order]&.customer
      return unless customer

      plan_state[:tasks][plan_state[:current]..].each do |t|
        t[:params][:customer_code] ||= customer.code
      end
    end
  end
end
```

### `PlannerDecomposer`

```ruby
module Assistant::AI
  class PlannerDecomposer
    DECOMPOSE_TOOL = {
      name: "decompose_plan",
      description: "Break a multi-intent message into discrete tasks with pre-extracted params",
      parameters: {
        type: "object",
        properties: {
          tasks: {
            type: "array",
            items: {
              type: "object",
              properties: {
                agent:  { type: "string", enum: Router::TASK_MAP.keys.map(&:to_s) },
                params: { type: "object" }
              },
              required: %w[agent params]
            }
          }
        }
      }
    }.freeze

    def self.decompose(user_message, intents)
      chat = RubyLLM.chat(model: "mistral-small-latest")
      chat.with_tool(DECOMPOSE_TOOL)
      response = chat.ask(<<~P)
        Break this message into discrete tasks, one per intent.
        Known intents: #{intents.join(', ')}
        Message: "#{user_message}"
        Return tasks in execution order. Extract all available params per task.
      P
      tasks = response.tool_calls.first&.arguments&.dig(:tasks) || []
      tasks.map { |t| { agent: t[:agent].to_sym, params: t[:params] || {} } }
           .select { |t| Router::TASK_MAP.key?(t[:agent]) }
    end
  end
end
```

The `enum` constraint plus the defensive `.select` filter keep the LLM from injecting unknown agents.

### `advance_with_params` overrides

Two no-confirm agents override `advance_with_params` to execute immediately:

```ruby
class Agents::FinishSessionAgent < Assistant::BaseAgent
  def advance_with_params(params)
    @collected = params.transform_keys(&:to_sym)
    resolve_event!  # may raise NeedsClarification
    @state = :done
    { action: :finish_session, params: { event_id: @event.id }, done: true,
      summary: "Session finished — Invoice #{@invoice_code} issued." }
  end
end
```

`FindCustomerAgent` similarly overrides — read-only, no confirmation, returns directly.

### Cancellation atomicity

`awaiting_confirm: true` is set immediately after decompose. No `ToolExecutor.run` happens until the user confirms. Cancellation clears `active_plan`. **Plan-level atomicity = the user choosing not to confirm**, not a transactional rollback.

Once execution starts, *partial* failure is possible: task 1 succeeds, task 2 fails. The Planner reports what completed and what failed; it does not undo task 1. Mirrors the conclusion in the superseded plan-execute PRD ("not feasible — domain operations have real-world side-effects").

## Error handling

### Error taxonomy

| Class | Origin | Handler | User experience |
|---|---|---|---|
| **Ambiguous resolution** (multiple matches, no match) | Sub-agent during `:resolving` | `NeedsClarification` → Router/Planner persists state, prompts user | "I found 2 customers named Juan — which one? `1.` Juan Dela Cruz (C-JDC) `2.` Juan Reyes (C-JRZ)" |
| **Unrecognised confirmation** (neither yes nor no) | Sub-agent during `:confirming` | Sub-agent re-prompts, stays in `:confirming` | "I didn't catch that — reply yes to confirm or no to cancel." |
| **Domain validation failure** (invalid state, validation, FK violation) | `ToolExecutor` calling AR | Caught in `ToolExecutor.run`, returned as `Result(ok: false, error:)` | "Couldn't start the session — Provider John Santos is already in another session." Active agent cleared so the user can retry. |
| **Out-of-scope intent** (delete, payment capture, export, etc.) | `IntentClassifier` returns `:out_of_scope` | `OutOfScope.respond` — fixed reply, no agent dispatch | "That's not something I can help with — try the admin interface for record deletion." |

### What does NOT happen

- **No silent retries.** A failure surfaces to the user. The next message starts fresh classification.
- **No LLM-driven recovery.** Every error path is deterministic Ruby.
- **No `rescue StandardError`.** `ToolExecutor` catches `ActiveRecord::RecordInvalid` and `ActiveRecord::RecordNotFound` only. Anything else bubbles → GoodJob retries → Sentry.

### Specific edge cases

- **Bare "yes" with no active agent.** Router finds `active_agent: nil`, falls through to classification, gets `:out_of_scope`. Reply: "I don't have a pending action — what would you like to do?"
- **Off-topic message during `:confirming`.** Agent's `:confirming` branch checks `affirmative?` (no), `negative?` (no), re-prompts. **No implicit context switch** — user must explicitly cancel before starting a new intent.
- **Walk-in fuzzy customer match.**
  - 0 results → auto-create at execute time (walk-in semantic per PRD §4)
  - 1 result → use it
  - 2+ → `NeedsClarification` with a numbered list. Agent's `:resolving` branch accepts `/\A\d+\z/` to resume resolution.
- **Partial multi-intent failure.** Planner reports "Step 1 completed (Juan queued — Q-XYZ). Step 2 failed: <error>." Retry-step UX is **not in v1 scope** — user starts fresh.
- **Bad intent in decomposed plan.** `PlannerDecomposer` filters via `.select { |t| Router::TASK_MAP.key?(t[:agent]) }`. Empty result → "I couldn't break this down — try one request at a time."
- **Tenant context loss.** Router asserts `Apartment::Tenant.current` matches the chat's organization tenant_name and raises if not.

### `OutOfScope`

```ruby
module Assistant::AI
  module OutOfScope
    REPLIES = {
      delete:  "I can't delete records — please use the admin interface.",
      export:  "I can't export data — please use the export tools.",
      payment: "I can only issue invoices, not capture payments.",
      default: "That's not something I can help with right now."
    }.freeze

    def self.respond(_user_message)
      REPLIES[:default]
    end
  end
end
```

Future: classify which kind of out-of-scope. v1 returns default.

## Testing strategy

### Per-layer

| Layer | Test type | Setup needed | What's mocked |
|---|---|---|---|
| `ToolExecutor` + orchestrators | Pure model spec | tenant, factories | Nothing — real AR, real transactions |
| `BaseAgent` (regex helpers, state serialize) | Unit spec | None | Nothing |
| Each `Agents::*` | Unit spec, two flavours | tenant, factories | `FieldExtractor.extract_*` returns fixed hashes |
| `IntentClassifier` | VCR cassette spec | None | LLM via VCR |
| `FieldExtractor.extract_*` | VCR cassette spec | None | LLM via VCR |
| `Planner` + `PlannerDecomposer` | VCR + integration | tenant, factories | LLM via VCR for decomposition; sub-agents real |
| `Router` | Integration spec | tenant, real chat, full stack | Nothing — runs end-to-end inside one example |
| End-to-end conversation | Feature spec via existing `llm_chat` helper | full stack | LLM via VCR |

### Cassette policy

VCR-backed specs (`IntentClassifier`, `FieldExtractor`, `PlannerDecomposer`, `llm_chat` v2 features) are **written without recorded cassettes**. The user records cassettes manually with `RERECORD_CASSETTES=1 bundle exec rspec <path>` and reviews the recorded interactions before committing.

Cassette directories:
- `spec/cassettes/assistant/ai/intent_classifier/`
- `spec/cassettes/assistant/ai/field_extractor/`
- `spec/cassettes/assistant/ai/planner_decomposer/`
- `spec/cassettes/assistant/ai/feature/walk_in_session/` (and one per intent feature spec)

### Sub-agent test pattern

Two specs per agent (resolve / confirm-yes / confirm-ambiguous). `FieldExtractor` is the **only** thing mocked. `Customer::Record.search`, `Catalog::Service.find_by`, `NeedsClarification` — all real. Fast, meaningful, no LLM.

```ruby
RSpec.describe Assistant::AI::Agents::WalkInSessionAgent do
  describe "#advance — fresh message" do
    it "extracts, resolves, and asks for confirmation" do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_session_fields)
        .and_return(customer_name: "Juan", service_names: ["haircut"], provider_name: "John")
      provider = create(:provider_profile, full_name: "John Santos")
      service  = create(:catalog_service, name: "Haircut", price: 250)
      customer = create(:customer_record, full_name: "Juan Dela Cruz")

      result = described_class.new.advance("start a haircut session for Juan to John")

      expect(result[:reply]).to include("Juan Dela Cruz", "Haircut", "John Santos")
      expect(result[:agent_state]).to include(state: :confirming)
    end
  end

  describe "#advance — confirming" do
    it "returns the start_walk_in_session action on yes" do
      result = described_class.new(confirming_state).advance("yes")
      expect(result).to include(action: :start_walk_in_session, done: true)
    end

    it "stays in confirming on ambiguous input" do
      result = described_class.new(confirming_state).advance("uhh")
      expect(result[:agent_state][:state]).to eq(:confirming)
      expect(result[:reply]).to match(/yes or no/i)
    end
  end
end
```

### What is NOT tested

- The LLM itself (mis-classifications are prompt-engineering issues caught in cassette review).
- Embedding centroid correctness (separate ML evaluation).
- PublicActivity / audited side-effects from v2 (existing model concerns continue to fire; their specs cover them).

### Coverage targets per phase

| Phase | What must be green to ship |
|---|---|
| Foundation (Router, BaseAgent, ToolExecutor, SessionStore, OutOfScope) | 100% line coverage on these files |
| Per agent | All three pattern specs green; one VCR-backed end-to-end |
| Planner | Two-task decomposition + execution + cancel + partial-failure |
| Cutover | One feature spec per intent driven through the v2 ingress flag |

## File layout

```
app/domains/assistant/ai_agents/assistant/
├── base_agent.rb                    # NEW (v2 plain Ruby state machine base)
└── ai/
    ├── router.rb
    ├── intent_classifier.rb
    ├── field_extractor.rb
    ├── tool_executor.rb
    ├── session_store.rb
    ├── session_orchestrator.rb
    ├── order_editor.rb
    ├── broadcaster.rb
    ├── out_of_scope.rb
    ├── planner.rb
    ├── planner_decomposer.rb
    └── agents/
        ├── create_customer_agent.rb
        ├── update_customer_agent.rb
        ├── find_customer_agent.rb
        ├── queue_customer_agent.rb
        ├── walk_in_session_agent.rb
        ├── finish_session_agent.rb
        ├── add_order_agent.rb
        ├── remove_order_agent.rb
        └── issue_invoice_agent.rb

spec/ai_agents/assistant/ai/
├── router_spec.rb
├── intent_classifier_spec.rb        # VCR — record manually
├── field_extractor_spec.rb          # VCR — record manually
├── tool_executor_spec.rb            # No LLM
├── session_store_spec.rb
├── session_orchestrator_spec.rb     # No LLM
├── order_editor_spec.rb             # No LLM
├── out_of_scope_spec.rb
├── planner_spec.rb
├── planner_decomposer_spec.rb       # VCR — record manually
└── agents/
    └── *_spec.rb                    # FieldExtractor stubbed; ToolExecutor real
spec/ai_agents/assistant/ai/feature/
└── walk_in_session_spec.rb          # llm_chat helper, VCR — record manually
                                    # one feature spec per intent — same pattern
```

### Migrations

```ruby
# db/migrate/<timestamp>_add_ai_session_to_assistant_chats.rb
add_column :assistant_chats, :ai_session, :jsonb, default: {}, null: false
add_index  :assistant_chats, :ai_session, using: :gin

# Feature flag — prefer Organization#settings JSONB if present.
# Otherwise:
add_column :organizations, :care_connect_v2_enabled, :boolean, default: false, null: false
```

### Naming collision — `Assistant::BaseAgent`

The current `Assistant::BaseAgent` (extends `RubyLLM::Agent`, used by v1 sub-agents) is renamed to `Assistant::ChatBaseAgent` in Phase 0 — a mechanical, behaviour-neutral rename. v2's `BaseAgent` then owns the unqualified name.

## Rollout phases

| Phase | Deliverable | Gate |
|---|---|---|
| **0. Rename** | `Assistant::BaseAgent` → `Assistant::ChatBaseAgent` for v1 agents. | v1 specs green |
| **1. Foundation** | Migration, `SessionStore`, v2 `BaseAgent`, `Broadcaster`, `OutOfScope`, `ToolExecutor` skeleton, `IntentClassifier` (LLM fallback only), `Router` (no Planner branch). | Foundation specs green; manual smoke test of routing path with one stub agent |
| **2. First agent end-to-end** | `WalkInSessionAgent` + `SessionOrchestrator` + `FieldExtractor.extract_session_fields` + `:start_walk_in_session` action. Wire feature flag in `ChatAskJob`. | Walk-in feature spec green (cassettes recorded manually); demo to one tenant on staging |
| **3. Customer agents** | `CreateCustomer`, `UpdateCustomer`, `FindCustomer` | Per-agent specs green; staging acceptance |
| **4. Order/invoice agents** | `AddOrder`, `RemoveOrder`, `IssueInvoice`, `OrderEditor` | Per-agent specs green |
| **5. Queue & finish** | `QueueCustomer`, `FinishSession` | Per-agent specs green |
| **6. Planner** | `Planner`, `PlannerDecomposer`, `advance_with_params` overrides on no-confirm agents | Two-task decomposition spec, cancel spec, partial-failure spec |
| **7. Embedding fast-path** | Recompute centroids; flip `IntentRouter` to return v2 intents at high confidence | LLM call count drop measurable in staging |
| **8. Production rollout** | Enable `care_connect_v2_enabled` per pilot org; widen | Pilot org reports correct behaviour for ≥1 week |
| **9. v1 sunset** | After ≥1 month at 100% v2: delete `Assistant::ChatAI`, `*::SubAgentTool`s, v1 cassettes. | Zero v1-flagged orgs |

A pilot org gets the flag flipped only once **all** intents it uses are implemented (not all 9 — only the ones it actually triggers).

## Documentation updates

- `docs/prd/care_connect_v2.md` — copy of the input PRD with a "Status: superseded by spec at …" header pointing here.
- `docs/prd/plan_execute_multi_agent.md` — header line: "Status: superseded — see `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md`."
- `docs/adr/0011-sub-agent-inject-halt-pattern.md` — add a "Superseded for v2 path" note (still applies to v1 until sunset).
- New ADR — `docs/adr/0013-task-scoped-agent-architecture.md` — short ADR pointing at this spec, recording the decision and tradeoffs.

## Out of scope for v2.0

- Retry-step UX for partial multi-intent failure (user starts fresh).
- Cross-task parallelism in the Planner.
- Plan persistence outside `ai_session` (no `ExecutionPlan` AR model).
- FB Messenger ingress on v2 (stays on v1 until v2.1).
- Multi-language confirmation regex (English only).
- New intents — `:cancel_session`, `:reschedule_session`, refunds, deletions — out of scope by PRD §9.2.

## Success criteria

Maps PRD §10 onto this spec:

| PRD §10 | Where covered |
|---|---|
| #1 Happy path with confirmation | "The 9 sub-agents" tables |
| #2 Ambiguous customer surfaces choice | "Error handling" — `NeedsClarification` |
| #3 Walk-in auto-create | `WalkInSessionAgent` row + 0-results branch |
| #4 Bare "yes" not acted upon | "Specific edge cases" |
| #5 Out-of-scope refused gracefully | `OutOfScope` |
| #6 Multi-intent decomposed correctly | "Planner — multi-intent" |
| #7 Cancelled plan executes nothing | "Cancellation atomicity" |
| Performance: classification < 800ms, extraction < 1s, walk-in < 4s | Achieved via embedding fast-path (Phase 7) + single LLM call per turn budget. |
| Quality: each layer independently unit-testable | "Testing strategy" — per-layer table |
