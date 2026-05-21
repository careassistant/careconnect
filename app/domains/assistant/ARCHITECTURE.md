# Assistant Domain Architecture (v3)

The Assistant domain owns the AI chat layer of Care Connect: it classifies
staff messages, dispatches them to an LLM-driven orchestrator with a sliced
tool inventory, and emits replies through `ChatChannel`.

v3 replaces the v2 task-scoped state-machine architecture. v2 was removed
on branch `care-connect-v3-agent` — see ADR 0014.

## Layers

```
ChatAskJob (GoodJob)
     │
     ▼
Assistant::Orchestrator (turn driver)
     │
     ├── 1. Assistant::ConfirmGate.negative? + pending → short-circuit "Okay, cancelled."
     ├── 2. Assistant::CategoryClassifier (Mistral Small) → 5 categories
     │        (skipped on bare affirmative + pending — inherits prior category)
     ├── 3. :out_of_scope → short-circuit fixed refusal
     ├── 4. Assistant::ConfirmGate.evaluate → :open | :closed
     ├── 5. Assistant::OrchestratorAgent.find(chat.id, category:, gate:, pending_summary:)
     │        RubyLLM::Agent — instructions + tools blocks evaluated per turn
     │        Uses .find (not .new) to work around ruby_llm 1.14.1 tool-cache leak
     ├── 6. agent.ask(message)
     │        ruby_llm drives DeepSeek v4 Pro tool-use loop:
     │          ├── LLM emits tool_use blocks
     │          ├── Tool classes (Assistant::Tools::*) execute against ActiveRecord
     │          └── LLM emits final text response
     ├── 7. SessionStore: set or clear pending_action based on response
     └── 8. Broadcast: chat.ask persists assistant message → after_commit fires
             ChatChannel.broadcast_to(account, message) automatically
```

## Modules

| Module | Responsibility |
|---|---|
| `Assistant::Orchestrator` | Turn driver. Classify → eval gate → resolve agent → ask → update pending → broadcast. |
| `Assistant::OrchestratorAgent` | `RubyLLM::Agent` subclass — model "deepseek-v4-pro" (assume_model_exists), `instructions do ... end`, `tools do ... end`, inputs(category, gate, pending_summary). |
| `Assistant::CategoryClassifier` | Mistral Small structured-output classifier (5 categories). |
| `Assistant::ConfirmGate` | Regex-anchored affirmative/negative/confirmation matching + gate evaluation. |
| `Assistant::PromptBuilder` | `BASE_PROMPT`, `CONFIRMED_NUDGE`, `OUT_OF_SCOPE_REPLY` constants. |
| `Assistant::ToolRegistry` | category × gate → tool classes. |
| `Assistant::SessionStore` | `ai_session.pending_action` writer (one-turn-sticky). |
| `Assistant::Broadcaster` | Short-circuit broadcasts (negative, out-of-scope). LLM-path broadcasting is automatic via `Assistant::Message#after_commit`. |
| `Assistant::SessionOrchestrator` | Transactional session finisher (reused from v2). Method: `finish!(event:)`. |
| `Assistant::Tools::*` | Fourteen `RubyLLM::Tool` subclasses (9 read, 5 write). |

## Tool inventory

**Reads (9):** find_customer, find_provider, find_service, list_queue,
list_available_providers, find_active_session, count_walk_ins_today,
count_new_customers_today, orders_summary_today

**Writes (5):** create_customer, update_customer, queue_customer,
start_queued_session, finish_session

## Category → tools

| Category | Tools loaded |
|---|---|
| `:customer_ops` | find_customer + (writes: create/update_customer) |
| `:session_ops`  | find_customer, find_provider, find_service, list_queue, list_available_providers, find_active_session + (writes: queue_customer, start_queued_session, finish_session) |
| `:report`       | list_queue + count_walk_ins_today + count_new_customers_today + orders_summary_today (read-only; gate forced :closed) |
| `:multi`        | all 14 tools |
| `:out_of_scope` | none (short-circuit before LLM call) |

## Session lifecycle

Sessions flow through a single canonical state machine:

```
   (none) ──queue_customer──> :upcoming ──start_queued_session──> :in_session ──finish_session──> :occured
```

There is no "create a fresh in-session" path. The LLM composes
`queue_customer` → `start_queued_session` as two tool_use blocks in one
confirmed turn for walk-ins, or calls `start_queued_session` alone to
promote a customer who's already queued. To finish a session,
`find_active_session(customer_id)` returns the event_id needed by
`finish_session`.

## Report intent

Pure-read operational snapshot. Triggered by phrasings like "report",
"status update", "how's today going", "summary". The `:report` category
loads 4 read tools (list_queue + 3 today-scoped aggregate tools). The
LLM composes them — all four for a full report, just one for scoped
queries. Gate stays `:closed` permanently; no writes, no confirmation.

## Session state

`Assistant::Chat#ai_session` JSONB holds at most:
```json
{ "pending_action": { "summary": "...", "category": "customer_ops", "set_at": "..." } }
```

One-turn-sticky: cleared on next non-affirmative user message.

## LLM providers

| Job | Provider | Model | Notes |
|---|---|---|---|
| Classification | Mistral | `mistral-small-latest` | Structured output via RubyLLM::Schema |
| Orchestration (tool-use loop) | DeepSeek | `deepseek-v4-pro` | `assume_model_exists: true` (not in ruby_llm registry) |

DeepSeek registered via `config/initializers/ruby_llm.rb` (`config.deepseek_api_key`).

## See also

- v3 design spec: `docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`
- v3 implementation plan: `docs/superpowers/plans/2026-05-20-care-connect-v3.md`
- ADR 0014: `docs/adr/0014-llm-orchestrator-architecture.md`
- ADR 0013 (superseded): `docs/adr/0013-task-scoped-agent-architecture.md`
