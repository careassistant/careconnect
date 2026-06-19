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
     ├── 2. CategoryClassifier → 8 categories (centroid-first, LLM fallback)
     │        CentroidClassifier (local, ~5–20 ms) attempted first:
     │          confident single match → category returned immediately, no LLM call
     │          two+ categories above threshold → :multi, no LLM call
     │          nil (low confidence) → falls back to Mistral Small structured output
     │        (skipped on bare affirmative + open dispatch — inherits prior category)
     ├── 3. :out_of_scope → fixed refusal + close dispatch
     ├── 4. :meta → GuideAgent (read-only Q&A agent, no dispatch)
     │        If an ops category answer lacks fulfillment, DispatchAgent returns
     │        `status: "unfulfilled"` and Orchestrator surfaces that message.
     ├── 5. ConfirmGate.evaluate → :open | :closed   (feeds safety invariant)
     ├── 6. resolve_chat_dispatch
     │        Reuse the open DispatchAgent child chat if one exists,
     │        otherwise create a fresh DispatchAgent (chat.children).
     ├── 7. iteration cap check (>= 10 user turns → forced fallback + close)
     ├── 8. prior_status = previous_dispatch_status(chat_dispatch)
     ├── 9. dispatch_resp = chat_dispatch.ask(message)
     │        DeepSeek v4 Pro — structured JSON output:
     │          { status, prompt, confirmation_message, tool_names }
     │        Can call READ tools to gather facts; never writes.
     ├── 10. ParsedDispatchResponse.from(dispatch_resp)   defensive parse
     │
     ├── 11a. status == "done":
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
     ├── 11b. status == "auto":
     │         ephemeral message emitted, then immediately runs ActorAgent
     │         (same as "done" but surfaces a working message to the user first)
     │
     ├── 11c. status == "confirmation" or "pending":
     │         parent.add_message(role: :assistant, content: confirmation_message)
     │
     └── 11d. parse failure / unknown status:
              parent.add_message(role: :assistant, content: PARSE_FAILURE_REPLY)
```

Auto-broadcast: only parent chats broadcast via
`Assistant::Message#after_commit` (child dispatch/actor chats are internal
scratchpads — they never reach staff directly).

## Modules

| Module | Responsibility |
|---|---|
| `Assistant::Orchestrator` | Turn driver. Classify → resolve dispatch → ask → branch on status → write to parent. Includes abort signalling and slow-response warning. |
| `Assistant::DispatchAgent` | `RubyLLM::Agent` subclass — planner. Model `deepseek-v4-pro`. Reads-only callable tool set + full tool catalog in prompt. Emits structured JSON `{status, prompt, confirmation_message, tool_names}`. |
| `Assistant::ActorAgent` | `RubyLLM::Agent` subclass — executor. Model `mistral-small-latest`. Callable tools constrained to the orchestrator's `tool_whitelist` (intersection of dispatch-named tools, category whitelist, and gate). Narrates the result. |
| `Assistant::BaseAgent` | Concern providing `create_agent!` factory that stamps `chat.agent = <ClassName>`. |
| `Assistant::GuideAgent` | `RubyLLM::Agent` subclass — read-only lane. Model `mistral-small-latest`. Answers `:meta` (platform knowledge from `Assistant::PlatformKnowledge`), `:lookup` (live entity reads), and `:report` (stats composed from the four read tools). Has only read tools; never writes or confirms. The `Orchestrator` routes `:meta`, `:lookup`, and `:report` to it. |
| `Assistant::ParsedDispatchResponse` | Frozen Struct. `from(response)` defensively parses dispatch JSON (handles Hash with string/symbol keys, JSON string, nil, malformed payloads). |
| `Assistant::CategoryClassifier` | Hybrid classifier (8 categories). Tries `CentroidClassifier` first; falls back to Mistral Small structured output on low confidence. Categories: `:customer_ops`, `:session_ops`, `:report`, `:lookup`, `:attendance_ops`, `:multi`, `:meta`, `:out_of_scope`. `:lookup` routes single-entity read questions ("find Bob", "is Alice free?") to the GuideAgent read lane. |
| `Assistant::CentroidClassifier` | Cosine-similarity classifier. Embeds the message locally, scores against per-category centroids, returns a category symbol or `:multi` when confident, `nil` otherwise. `CONFIDENCE_THRESHOLD = 0.72`, `MARGIN_THRESHOLD = 0.08`. `INTENT_CATEGORIES` covers 6 embeddable categories: `:customer_ops`, `:session_ops`, `:report`, `:lookup`, `:attendance_ops`, `:meta`. |
| `Assistant::CategoryCentroids` | Corpus of example phrases (6 embeddable categories: `:customer_ops`, `:session_ops`, `:report`, `:lookup`, `:attendance_ops`, and `:meta`) + centroid computation and memoization. Preloaded at boot via `config/initializers/assistant_centroids.rb`. |
| `Assistant::ConfirmGate` | Regex-anchored affirmative/negative/confirmation matching + gate evaluation. Floor for the safety invariant in §Safety. |
| `Assistant::PromptBuilder` | `OUT_OF_SCOPE_REPLY`, `META_REPLY`, and other shared prompt strings. |
| `Assistant::ToolRegistry` | category × gate → tool classes. `TOOL_CLASSES` is also the source of the dispatch tool catalog. |
| `Assistant::SessionStore` | `pending?(chat)` queries `chat.children.status_open.where(agent: DispatchAgent.name)`. Open dispatch chat IS the pending state. |
| `Assistant::SessionOrchestrator` | Transactional session finisher (reused from v2). Method: `finish!(event:)`. |
| `Assistant::Embedder` | Thin wrapper over `VectorEmbedding::Model.embed`. Raises `Embedder::Error` on failure, isolating the Assistant domain from the shared concern. |
| `Assistant::Tools::*` | Twenty `RubyLLM::Tool` subclasses (10 read, 5 write, 5 auto). |

## Tool inventory

**Reads (10):** find_customer, find_provider, find_service, find_product,
list_queue, list_available_providers, find_active_session, count_walk_ins_today,
count_new_customers_today, orders_summary_today

**Auto (5, trusted):** create_customer, queue_customer, transfer_customer,
start_queued_session, add_item_to_order — execute without a confirmation gate
(no user confirmation required before ActorAgent calls them).

**Writes (5):** update_customer, cancel_queued_customer, finish_session,
mark_provider_late, mark_provider_unavailable

## Category → tools

| Category | Tools loaded |
|---|---|
| `:customer_ops` | find_customer + (writes: create/update_customer) |
| `:session_ops`  | find_customer, create_customer, find_provider, find_service, find_product, list_queue, list_available_providers, find_active_session, add_item_to_order + (writes: queue_customer, start_queued_session, finish_session) |
| `:report`       | list_queue, count_walk_ins_today, count_new_customers_today, orders_summary_today (read-only; gate forced :closed) |
| `:attendance_ops` | find_provider + (writes: mark_provider_late, mark_provider_unavailable) |
| `:multi`        | all 20 tools |
| `:meta`         | none (static reply, short-circuit before LLM call) |
| `:out_of_scope` | none (static refusal, short-circuit before LLM call) |

**Read categories** (`:meta`, `:lookup`, `:report`) are answered by `GuideAgent` in a single call and do not open a dispatch.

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
   `ConfirmGate.affirmative?` (so `ConfirmGate.evaluate(chat, message, previous_message) == :open`).

If either invariant fails, `compute_allowed_writes` strips all `write?` tools
from ActorAgent's `tool_whitelist`. The actor can still narrate but cannot
mutate AR. This guards against prompt-injection / jailbreak attempts that
push dispatch directly to `status: "done"`.

Parse failures (`ParsedDispatchResponse` returns EMPTY) degrade to a
clarification prompt — never to an execution.

## Abort mechanism

Staff can cancel an in-flight LLM turn by sending a negative message ("no",
"cancel", etc.) while a dispatch is open. The orchestrator:

1. Writes a cache key `chat.to_gid(abort: :orchestrator).to_param` with the
   current timestamp (`force_abort!`), expiring in 30 minutes.
2. The running pipeline polls `force_abort?` after `dispatch_resp` returns and
   again inside `run_actor` after `actor_chat.ask`. If the abort timestamp is
   newer than the turn's `run_at`, the turn is killed via `AbortError`.
3. `AbortError` is rescue'd inside `run_actor` — the dispatch child is closed
   and no assistant message is emitted.

The 1-second `sleep` after dispatch response exists to give the abort flag time
to be set before `force_abort?` is checked.

## Slow-response warning

`with_slow_response_warning` wraps the `chat_dispatch.ask` call. A
`Concurrent::ScheduledTask` fires after `SLOW_RESPONSE_THRESHOLD = 45` seconds
and appends an ephemeral `"Still working on it, hang tight…"` message to the
parent chat. The task is cancelled in the `ensure` block if the dispatch
responds in time.

## LLM providers

| Job | Provider | Model | Notes |
|---|---|---|---|
| Classification (fallback) | Mistral | `mistral-small-latest` | Structured output via RubyLLM::Schema; only called when centroid confidence is insufficient |
| Classification (primary) | Local (`informers`) | `intfloat/multilingual-e5-large` | Cosine similarity via `CentroidClassifier`; no API call |
| Dispatch (planner) | DeepSeek | `deepseek-v4-pro` | `assume_model_exists: true`; structured JSON output |
| Actor (executor) | Mistral | `mistral-small-latest` | Tool-use loop, constrained whitelist |

DeepSeek registered via `config/initializers/ruby_llm.rb` (`config.deepseek_api_key`).

## See also

- Centroid classifier plan: `docs/superpowers/plans/2026-05-25-centroid-classifier.md`
- Two-agent pipeline spec: `docs/superpowers/specs/2026-05-22-orchestrator-v3-gap-fixes-design.md`
- Original v3 design spec: `docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`
- v3 implementation plan: `docs/superpowers/plans/2026-05-20-care-connect-v3.md`
- ADR 0014: `docs/adr/0014-llm-orchestrator-architecture.md`
- ADR 0013 (superseded): `docs/adr/0013-task-scoped-agent-architecture.md`
- OpenClaude architecture reference: `docs/OPEN_CLAUDE_ARCHITECTURE.md` (Coordinator mode §4)
