# Assistant Domain Architecture (v3)

The Assistant domain owns the AI chat layer of Care Connect: it classifies
staff messages, splits each turn between a planner (DispatchAgent) and an
executor (ActorAgent), and emits replies through `ChatChannel`.

v3 replaces the v2 task-scoped state-machine architecture. v2 was removed
on branch `care-connect-v3-agent` — see ADR 0014. The v3 pipeline itself
was further refined to a two-agent (dispatch/actor) split — see
`docs/superpowers/specs/2026-05-22-orchestrator-v3-gap-fixes-design.md`.

## Layers

```
ChatAskJob (GoodJob)
     │
     ▼
Assistant::Orchestrator (turn driver, transaction-wrapped)
     │
     ├── 1. ConfirmGate.negative? + open dispatch?  → cancel + close dispatch
     ├── 2. CategoryClassifier (Mistral Small) → 5 categories
     │        (skipped on bare affirmative + open dispatch — inherits prior category)
     ├── 3. :out_of_scope → fixed refusal + close dispatch
     ├── 4. ConfirmGate.evaluate → :open | :closed   (feeds safety invariant)
     ├── 5. resolve_chat_dispatch
     │        Reuse the open DispatchAgent child chat if one exists,
     │        otherwise create a fresh DispatchAgent (chat.children).
     ├── 6. iteration cap check (>= 10 user turns → forced fallback + close)
     ├── 7. prior_status = previous_dispatch_status(chat_dispatch)
     ├── 8. dispatch_resp = chat_dispatch.ask(message)
     │        DeepSeek v4 Pro — structured JSON output:
     │          { status, prompt, confirmation_message, tool_names }
     │        Can call READ tools to gather facts; never writes.
     ├── 9. ParsedDispatchResponse.from(dispatch_resp)   defensive parse
     │
     ├── 10a. status == "done":
     │         allowed_writes = compute_allowed_writes(
     │           named:        parsed.tool_names,
     │           category:     category,
     │           gate:         gate,
     │           prior_status: prior_status
     │         )
     │         # Safety invariant: writes require BOTH prior dispatch
     │         # turn == "confirmation" AND current message affirmative.
     │         # Otherwise → writes stripped from the whitelist.
     │
     │         ActorAgent.create_agent!(
     │           parent: chat, category:, tool_whitelist: allowed_writes
     │         ).ask(parsed.prompt)
     │         → executes the named tools, narrates the result
     │         → status_closed! (actor + dispatch)
     │         → parent.add_message(role: :assistant, content: actor_resp.content)
     │
     ├── 10b. status == "confirmation" or "pending":
     │         parent.add_message(role: :assistant, content: confirmation_message)
     │
     └── 10c. parse failure / unknown status:
              parent.add_message(role: :assistant, content: PARSE_FAILURE_REPLY)
```

Auto-broadcast: only parent chats broadcast via
`Assistant::Message#after_commit` (child dispatch/actor chats are internal
scratchpads — they never reach staff directly).

## Modules

| Module | Responsibility |
|---|---|
| `Assistant::Orchestrator` | Turn driver. Transaction-wrapped. Classify → resolve dispatch → ask → branch on status → write to parent. |
| `Assistant::DispatchAgent` | `RubyLLM::Agent` subclass — planner. Model `deepseek-v4-pro`. Reads-only callable tool set + full 14-tool catalog in prompt. Emits structured JSON `{status, prompt, confirmation_message, tool_names}`. |
| `Assistant::ActorAgent` | `RubyLLM::Agent` subclass — executor. Model `mistral-small-latest`. Callable tools constrained to the orchestrator's `tool_whitelist` (intersection of dispatch-named tools, category whitelist, and gate). Narrates the result. |
| `Assistant::BaseAgent` | Concern providing `create_agent!` factory that stamps `chat.agent = <ClassName>`. |
| `Assistant::ParsedDispatchResponse` | Frozen Struct. `from(response)` defensively parses dispatch JSON (handles Hash with string/symbol keys, JSON string, nil, malformed payloads). |
| `Assistant::CategoryClassifier` | Mistral Small structured-output classifier (5 categories). |
| `Assistant::ConfirmGate` | Regex-anchored affirmative/negative/confirmation matching + gate evaluation. Floor for the safety invariant in §Safety. |
| `Assistant::PromptBuilder` | `OUT_OF_SCOPE_REPLY` and other shared prompt strings. |
| `Assistant::ToolRegistry` | category × gate → tool classes. `TOOL_CLASSES` is also the source of the dispatch tool catalog. |
| `Assistant::SessionStore` | `pending?(chat)` queries `chat.children.status_open.where(agent: DispatchAgent.name)`. Open dispatch chat IS the pending state. |
| `Assistant::SessionOrchestrator` | Transactional session finisher (reused from v2). Method: `finish!(event:)`. |
| `Assistant::Tools::*` | Fourteen `RubyLLM::Tool` subclasses (9 read, 5 write). |

## Tool inventory

**Reads (9):** find_customer, find_provider, find_service, list_queue,
list_available_providers, find_active_session, count_walk_ins_today,
count_new_customers_today, orders_summary_today

**Writes (5):** create_customer, update_customer, queue_customer,
start_queued_session, finish_session

**(+1 future):** add_item_to_order (write)

## Category → tools

| Category | Tools loaded |
|---|---|
| `:customer_ops` | find_customer + (writes: create/update_customer) |
| `:session_ops`  | find_customer, find_provider, find_service, list_queue, list_available_providers, find_active_session + (writes: queue_customer, start_queued_session, finish_session) |
| `:report`       | list_queue + count_walk_ins_today + count_new_customers_today + orders_summary_today (read-only; gate forced :closed) |
| `:multi`        | all 14 tools |
| `:out_of_scope` | none (short-circuit before LLM call) |

DispatchAgent's *callable* tool set is the category list filtered to reads only
(`.select(&:read?)`). ActorAgent's *callable* tool set is the dispatch's named
`tool_names`, intersected with the category list and the gate.

## Session lifecycle

Sessions flow through a single canonical state machine:

```
   (none) ──queue_customer──> :upcoming ──start_queued_session──> :in_session ──finish_session──> :occured
```

For walk-ins, DispatchAgent emits a "done" payload whose `prompt` instructs
ActorAgent to call `queue_customer` then `start_queued_session` in sequence.
For a customer already queued, only `start_queued_session` is named.
`finish_session` is called after `find_active_session(customer_id)` resolves
the event_id during the dispatch read-tool phase.

## Report intent

Pure-read operational snapshot. Triggered by phrasings like "report",
"status update", "how's today going", "summary". DispatchAgent emits
`status: "done"` immediately (no confirmation step) with a prompt that
instructs ActorAgent to call the relevant read tool(s) and narrate.

For a FULL report, `tool_names` lists all four read tools (list_queue,
count_walk_ins_today, count_new_customers_today, orders_summary_today). For a
SCOPED query ("how many walk-ins?"), `tool_names` lists only the single tool.

## Dispatch / actor chat lifecycle

- The orchestrator's `chat:` parameter is the **parent** chat — what staff sees.
- A `DispatchAgent.create_agent!(parent: chat, ...)` creates a **child** chat
  whose `agent` column stores `"Assistant::DispatchAgent"`.
- An `ActorAgent.create_agent!(parent: chat, ...)` similarly creates a child.
- Child chats are internal scratchpads — they never broadcast (the
  `after_commit` hook guards with `return unless chat.parent_id.nil?`).
- Dispatch child closes when:
  1. dispatch emits `status: "done"` and ActorAgent finishes, OR
  2. staff sends a negative ("no") response while a dispatch is open, OR
  3. iteration cap (10 user turns) is hit.
- Actor child closes immediately after its single `ask`.

## Pending state

Pending state lives in the **open dispatch chat**, not in `ai_session`.

```ruby
SessionStore.pending?(chat)
  == chat.children.status_open.where(agent: "Assistant::DispatchAgent").exists?
```

`ai_session.pending_action` is no longer written by the orchestrator. The
column is retained for compatibility but its v3 contents are deprecated.

## Safety invariants

Write tools fire only when **both** of these hold simultaneously:

1. **Prior turn rule** — the immediately preceding assistant message in the
   open dispatch chat had `status: "confirmation"`.
2. **Regex floor** — the current user message matches
   `ConfirmGate.affirmative?` (so `ConfirmGate.evaluate(chat, message) == :open`).

If either invariant fails, `compute_allowed_writes` strips all `write?` tools
from ActorAgent's `tool_whitelist`. The actor can still narrate but cannot
mutate AR. This guards against prompt-injection / jailbreak attempts that
push dispatch directly to `status: "done"`.

Parse failures (`ParsedDispatchResponse` returns EMPTY) degrade to a
clarification prompt — never to an execution.

## LLM providers

| Job | Provider | Model | Notes |
|---|---|---|---|
| Classification | Mistral | `mistral-small-latest` | Structured output via RubyLLM::Schema |
| Dispatch (planner) | DeepSeek | `deepseek-v4-pro` | `assume_model_exists: true`; structured JSON output |
| Actor (executor) | Mistral | `mistral-small-latest` | Tool-use loop, constrained whitelist |

DeepSeek registered via `config/initializers/ruby_llm.rb` (`config.deepseek_api_key`).

## See also

- Two-agent pipeline spec: `docs/superpowers/specs/2026-05-22-orchestrator-v3-gap-fixes-design.md`
- Original v3 design spec: `docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`
- v3 implementation plan: `docs/superpowers/plans/2026-05-20-care-connect-v3.md`
- ADR 0014: `docs/adr/0014-llm-orchestrator-architecture.md`
- ADR 0013 (superseded): `docs/adr/0013-task-scoped-agent-architecture.md`
- OpenClaude architecture reference: `docs/OPEN_CLAUDE_ARCHITECTURE.md` (Coordinator mode §4)
