# Assistant Domain Architecture (v3)

The Assistant domain owns the AI chat layer of Care Connect: it classifies
staff messages, splits each turn between a planner (DispatchAgent) and an
executor (ActorAgent), and emits replies through `ChatChannel`.

**Current wiring note:** `ChatChannel#ask` currently dispatches to
`ReactChatJob` → `Assistant::ReactAgent` (a single-loop ReAct experiment),
not `ChatAskJob` → `Assistant::Orchestrator` (the pipeline this document
describes) — see `docs/assistant/react-agent-feature.md` for that agent's
design, rationale, and known gaps.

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
     ├── 1b. CommandParser.match → FAST PATH (deterministic queue/start/finish):
     │        run the tool chain directly, 0 LLM calls; emit reply + Broadcaster.push.
     │        Non-match → fall through. Skipped while a confirmation is pending
     │        (awaiting?). See §Fast path.
     ├── 2. resolve_category → 8 categories (client → centroid-first → LLM fallback)
     │        ClientClassification (browser payload, 0 ms server cost) checked first:
     │          version-matched + valid category → trusted immediately, no local embed
     │          missing / stale version / invalid category → falls through
     │        CentroidClassifier (local, ~5–20 ms) attempted on any client miss:
     │          confident single match → category returned immediately, no LLM call
     │          two+ categories above threshold → :multi, no LLM call
     │          nil (low confidence) → falls back to Mistral Small structured output
     │        topic_shifted?: client payload topic_shift used when present; otherwise
     │          DiscourseContinuity.topic_shift? (local bi-encoder, see below).
     │        Pending session: reuse prior category on continuation; on a topic
     │        shift discard the session + close children + reclassify
     │        (see §Discourse continuity & response gating).
     │     2b. prior_status = chat.ai_session["awaiting"]  # snapshot AFTER step 2,
     │           so a topic-shift discard reads as no prior status (feeds §Safety)
     ├── 3. :out_of_scope → fixed refusal + close dispatch
     ├── 4. :meta / :lookup / :analytics → DeskAgent (read lane, no dispatch)
     │        If an ops category answer lacks fulfillment, DispatchAgent returns
     │        `status: "unfulfilled"` and Orchestrator surfaces that message.
     ├── 5. ConfirmGate.evaluate → :open | :closed   (feeds safety invariant)
     ├── 6. resolve_chat_dispatch
     │        Reuse the open DispatchAgent child chat if one exists,
     │        otherwise create a fresh DispatchAgent (chat.children).
     ├── 7. iteration cap check (>= 10 user turns → forced fallback + close)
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
     ├── 10b. status == "auto":
     │         ephemeral message emitted, then immediately runs ActorAgent
     │         (same as "done" but surfaces a working message to the user first)
     │
     ├── 10c. status == "confirmation" or "pending":
     │         parent.add_message(role: :assistant, content: confirmation_message)
     │
     └── 10d. parse failure / unknown status:
              parent.add_message(role: :assistant, content: PARSE_FAILURE_REPLY)
```

Auto-broadcast: only parent chats broadcast via
`Assistant::Message#after_commit` (child dispatch/actor chats are internal
scratchpads — they never reach staff directly).

## Modules

| Module | Responsibility |
|---|---|
| `Assistant::Orchestrator` | Turn driver. Attempts the deterministic fast path first, then classify → resolve dispatch → ask → branch on status → write to parent. Includes abort signalling and slow-response warning. |
| `Assistant::CommandParser` | Pure, no-side-effect recognizer for the structured commands the frontend emits. `match(message)` → `Match(intent:, slots:)` or `nil` via an ordered regex grammar (`:finish`, `:start`, `:queue_new`, `:queue_new_bare`). Captures an optional phone on the queue-new forms. |
| `Assistant::Orchestrator::FastPath` | Concern on `Orchestrator`. `attempt_fast_path(message)` runs a matched command's tool chain directly in a transaction, composes the reply from each tool's `summary`, then `Broadcaster.push` — mirroring `run_actor`'s tail. Tool `{error:}` rolls back with a humanized `:failure`. Skipped while `awaiting?`. See §Fast path. |
| `Assistant::DispatchAgent` | `RubyLLM::Agent` subclass — planner. Model `deepseek-v4-pro`. Reads-only callable tool set + full tool catalog in prompt. Emits structured JSON `{status, prompt, confirmation_message, tool_names}`. |
| `Assistant::ActorAgent` | `RubyLLM::Agent` subclass — executor. Model `mistral-small-latest`. Callable tools constrained to the orchestrator's `tool_whitelist` (intersection of dispatch-named tools, category whitelist, and gate). Narrates the result. |
| `Assistant::BaseAgent` | Concern providing `create_agent!` factory that stamps `chat.agent = <ClassName>`. |
| `Assistant::DeskAgent` | `RubyLLM::Agent` subclass — read-only lane. Model `mistral-small-latest`. Answers `:meta` (platform knowledge from `Assistant::PlatformKnowledge`), `:lookup` (live entity reads), and `:analytics` (stats composed from read tools + the `analyze` tool). Has only read tools; never writes or confirms. The `Orchestrator` routes `:meta`, `:lookup`, and `:analytics` to it. |
| `Assistant::ParsedDispatchResponse` | Frozen Struct. `from(response)` defensively parses dispatch JSON (handles Hash with string/symbol keys, JSON string, nil, malformed payloads). |
| `Assistant::CategoryClassifier` | Hybrid classifier (8 categories). Tries `CentroidClassifier` first; falls back to Mistral Small structured output on low confidence. Categories: `:customer_ops`, `:session_ops`, `:analytics`, `:lookup`, `:attendance_ops`, `:multi`, `:meta`, `:out_of_scope`. `:lookup` routes single-entity read questions ("find Bob", "is Alice free?") to the DeskAgent read lane. `:analytics` (formerly `:report`) routes stats/revenue/trend queries to the DeskAgent analytics lane. |
| `Assistant::CentroidClassifier` | Cosine-similarity classifier. Embeds the message locally, scores against per-category centroids, returns a category symbol or `:multi` when confident, `nil` otherwise. `PROBABILITY_THRESHOLD = 0.38`, `PROBABILITY_MARGIN = 0.15` (pass 1); `NEAREST_EXAMPLE_THRESHOLD = 0.55`, `NEAREST_EXAMPLE_MARGIN = 0.05` (pass 2). `INTENT_CATEGORIES` covers 6 embeddable categories: `:customer_ops`, `:session_ops`, `:analytics`, `:lookup`, `:attendance_ops`, `:meta`. Now runs two passes over one embedding: the mean-centroid scorer (pass 1), then — only on its `nil` result — a nearest-example (max-pooling) raw-cosine pass (pass 2) that converts would-be LLM fallbacks into local categories without changing any confident route or `:multi` tie. |
| `Assistant::CategoryCentroids` | Corpus of example phrases (6 embeddable categories: `:customer_ops`, `:session_ops`, `:analytics`, `:lookup`, `:attendance_ops`, and `:meta`) + centroid computation and memoization. Preloaded (with the `Reranker`) in the GoodJob worker process at boot via `config/initializers/assistant_preload.rb` (gated on `GoodJob.cli?` — the Assistant runs in jobs, so the web process stays lean). Also exposes `frontend_examples` (intent categories + `:continuation`/`:new_request`) and `version` (SHA-256 of the examples JSON) for the browser trust boundary — see `ClientClassification`. |
| `Assistant::ClientClassification` | Value-object guard for the browser's per-turn prediction. `from(payload)` validates `version == CategoryCentroids.version` and `category ∈ INTENT_CATEGORIES`; exposes `#category` and `#topic_shift` only when both checks pass, otherwise returns `nil` so the server re-classifies. The browser sends `{ version, category, topProb, margin, topicShift? }` — any field missing or stale version → untrusted. See `docs/assistant/frontend_classifier.md`. |
| `Assistant::ConfirmGate` | Regex-anchored affirmative/negative/confirmation matching + gate evaluation. Floor for the safety invariant in §Safety. |
| `Assistant::PromptBuilder` | `OUT_OF_SCOPE_REPLY`, `META_REPLY`, and other shared prompt strings. |
| `Assistant::ToolRegistry` | category × gate → tool classes. `TOOL_CLASSES` is also the source of the dispatch tool catalog. |
| `Assistant::SessionStore` | `pending?(chat)` returns `chat.ai_session["awaiting"].present?` — parent chat `ai_session` is the single source of truth; `clear(chat)` sets `ai_session = {}` |
| `Assistant::SessionOrchestrator` | Transactional session finisher (reused from v2). Method: `finish!(event:)`. |
| `Assistant::Embedder` | Thin wrapper over `VectorEmbedding::Model.embed`. Raises `Embedder::Error` on failure, isolating the Assistant domain from the shared concern. |
| `Assistant::DiscourseContinuity` | Local bi-encoder discourse detector (e5, no API). `topic_shift?` / `continuation?` (user→user subject continuity via contrastive centroid margins) + `response_to?` facade delegating to `ResponseGate`. Used by the orchestrator's topic-shift discard and dispatch continuation decision. |
| `Assistant::ResponseGate` | Response-vs-shift detector via the local cross-encoder `Reranker`. `response_to_options?` (bounded prompts) / `response_to_prompt?` (open-ended: frame anchor + prior user message + catalog pre-gate + pronoun map). Safe-defaults to "response" on reranker failure. |
| `Assistant::Reranker` | Thin wrapper over the local `informers` `"reranking"` cross-encoder pipeline (`jina-reranker-v2-base-multilingual`). `rank(query, documents)` → sigmoid-scored ranked docs. No API. |
| `Assistant::PendingPromptContext` | Assembles `ResponseGate` inputs from chat state: option labels, lane frame anchor, prior user message, catalog terms (`Catalog::Service/Product`), pronoun→entity map. |
| `Assistant::DialogueEntities` | Derives a pronoun→entity map (her/him/them → last customer/provider) from `Chat#all_tool_calls` results, for `ResponseGate` pronoun resolution. |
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
| `:analytics`    | list_queue, count_walk_ins_today, count_new_customers_today, orders_summary_today + `analyze` tool (read-only; gate forced :closed) |
| `:attendance_ops` | find_provider + (writes: mark_provider_late, mark_provider_unavailable) |
| `:multi`        | all 20 tools |
| `:meta`         | none (static reply, short-circuit before LLM call) |
| `:out_of_scope` | none (static refusal, short-circuit before LLM call) |

**Read categories** (`:meta`, `:lookup`, `:analytics`) are answered by `DeskAgent` in a single call and do not open a dispatch.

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

## Fast path (deterministic command short-circuit)

The chat frontend emits structured, slot-filled commands from
`useCommandTemplates.js` (e.g.
`start Jane #Qabc Massage #SVC-AB with Cruz #PAB`). For these the intent and the
codes are unambiguous, so the three LLM round-trips (classify → dispatch → actor)
are pure latency. `Orchestrator#attempt_fast_path` (the first line of
`run_pipeline`) recognizes them deterministically and runs the tool chain
directly — **0 LLM calls**. On any non-match it returns `false` and the normal
pipeline runs verbatim, so the path is opportunistic and additive.

**`Assistant::CommandParser`** — pure, side-effect-free. `match(message)` runs an
ordered regex grammar and returns `Match(intent:, slots:)` or `nil`:

| Intent | Shape (literal text) | Tool chain |
|---|---|---|
| `:finish` | `finish the session for <name> #<Q>` | `finish_session` |
| `:start` | `start <name> #<Q> <svc> #<SVC-> with <pro> #<P>` | `start_queued_session` |
| `:queue_new` | `queue customer <name> [<phone>] for <pro> #<P>` | `create_customer` → `queue_customer` |
| `:queue_new_bare` | `queue customer <name> [<phone>]` | `create_customer` → `queue_customer` |

Code prefixes disambiguate: `Q…` = `Calendar::Event` hashid (`find_by_hashid`),
`P…` = `Provider::Profile#code`, `SVC-…` = `Catalog::Service#code`. The queue-new
forms capture an optional trailing phone (normalized to digits/`+`, key omitted
when absent). Match order puts `:queue_new` (with provider) before
`:queue_new_bare`.

**`Assistant::Orchestrator::FastPath`** — concern mixed into `Orchestrator`.
`attempt_fast_path` is skipped while a confirmation/answer is pending
(`awaiting?`) so it never hijacks an in-flight flow. It runs the chain in a
`transaction`, threads the created customer code into `queue_customer`, composes
the reply from each tool's `summary`, then `Broadcaster.push`. A tool `{error:}`
rolls back and surfaces a humanized `:failure` message. When a queue-new phone
already belongs to a customer, the existing record is queued (de-dup) instead of
failing on the duplicate.

The fast path calls the same `Assistant::Tools::*` classes the ActorAgent would,
so the cashier gate (`cashier_required?`) and per-tool broadcasts are unchanged —
only the LLM choosing/narrating is removed. `finish_session` runs immediately
here: an exact grammar match carries none of the ambiguity the §Safety
confirmation guards against (and `queue`/`start`/`create` are `trusted?` writes
that also run immediately).

**Frontend coupling:** the session-op service slots serialize the `#SVC-…` code
(`useCommandTemplates.js`) so `:start` is parseable, and `enqueueCustomerTemplates`
offers an optional-phone variant alongside the no-phone one.

## Analytics lane (`:analytics` category)

The `:analytics` category (formerly `:report`) routes to `DeskAgent` for a
single call — no `DispatchAgent`, no confirmation gate. It covers two sub-modes:

**Canonical reports** — fixed operational snapshots triggered by "report",
"status update", "how's today going", "summary". DeskAgent composes the answer
from the four fixed read tools: `list_queue`, `count_walk_ins_today`,
`count_new_customers_today`, `orders_summary_today`. These tools remain
unchanged from v3.

**Analytics query builder** — flexible aggregated queries ("revenue this week",
"top services by revenue", "busiest provider"). DeskAgent calls the `analyze`
tool, which accepts a JSON spec and executes it against whitelisted AR models.
Three internal units:

- `Analytics::Registry` — whitelist data: 8 queryable models (`Calendar::Event`,
  `Commerce::Order`, `Commerce::OrderItem`, `Customer::Record`,
  `Provider::Profile`, `Catalog::Service`, `Catalog::Product`,
  `Practitioner::Profile`), whitelisted filters (indexed columns only),
  groups, aggregates, and projections per model.
- `Analytics::Spec` — validates the incoming JSON query spec against the
  registry; returns `Result(query:)` or `Result(error:)`.
- `Analytics::Query` — executes a validated `Spec::Query` against ActiveRecord,
  returning aggregate results or record projections.

**Guarantees:**
- Read-only: no `INSERT`/`UPDATE`/`DELETE`; no `unscoped` or cross-tenant
  `switch`.
- No bulk PII: record-mode projection whitelist excludes raw identifiers;
  capped at ~25 rows per result.
- Indexed filters only: every whitelisted filter column has a database index
  (enforced by `Analytics::Registry` guard).
- Aggregate cap: ~50 group rows maximum.
- Multi-tenant safe: all models are tenant-scoped via `ros-apartment`; the
  `analyze` tool never calls `Apartment::Tenant.switch`.
- Line-item grouping (Order → OrderItem → Catalog::Service/Product) is the
  only cross-table path — no other join chains in v1.

DeepSeek v4 Pro drives the analytics lane (same model as the existing
`DeskAgent` / `DispatchAgent`).

**Charts** — charts are derived from the `analyze` tool **calls** that actually
ran during the desk turn, not from an LLM directive (the model frequently omits
one even when the answer is obviously chartable). After `desk.ask`,
`Orchestrator#attach_charts!` collects the new `analyze` tool calls on the desk
chat (`recent_analyze_calls`, matched by `ChartDeriver::ANALYZE_TOOL_NAME`).
`Assistant::ChartDeriver` turns each aggregate call that has a `group_by` into a
`ChartBuilder` directive — inferring `line` vs `bar` from the dimension and
merging calls that differ only in `date_range` into one comparison chart.
`Assistant::ChartBuilder` then recomputes faithful numbers via `Analytics::Spec`
+ `Analytics::Query` (the canonical path) and returns render-ready
`{type, title, x_key, series, rows}`. The figures are therefore server-computed —
the LLM never transcribes a number. Two time-based series (differing only in
`date_range`) align by position for comparison; categorical series merge by key.
Money values carry a numeric `magnitude` (bar height) plus a `…__display` cell
(formatted, for tooltips). A scalar `analyze` call (no `group_by`) yields no
chart. A chart failure silently drops `charts` and never breaks the text reply.
The frontend renders them with `AnalyticsChart.jsx` (recharts) under the message
text. `DeskAgent` is instructed to call `analyze` WITH a `group_by` (and to make
two date-ranged calls for comparisons) so the visuals get produced.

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
  3. iteration cap (10 user turns) is hit, OR
  4. a topic shift discards the pending session — `resolve_category` closes
     **all** open desk/dispatch children (see **Discourse continuity & response
     gating**).
- Actor child closes immediately after its single `ask`.

## Pending state

Pending state lives on the **parent chat's `ai_session`**, the single source of
truth for "is there an action awaiting the user":

```ruby
chat.ai_session
  # => { "category" => "session_ops", "awaiting" => "confirmation" }

SessionStore.pending?(chat)
  == chat.ai_session["awaiting"].present?
```

`awaiting` is one of `"confirmation"` / `"pending"` (write/dispatch lane) or
`"followup"` (read/desk lane). The orchestrator sets it on confirmation,
pending, and follow-up turns (`set_awaiting!`) and clears it on execution,
cancellation, out-of-scope, and iteration-cap (`SessionStore.clear`). Child
dispatch/desk chats are pure LLM scratchpads and no longer carry `ai_session`.

`resolve_category` reuses `ai_session["category"]` when the user's message is a
confirmation of the prior turn (deterministic `ConfirmGate` check, branched per
lane); otherwise it re-classifies as a new goal. A read-lane aside preserves an
open write `awaiting` so staff can ask "how's today going?" mid-confirmation and
resume. This decision is refined by two local detectors — see **Discourse
continuity & response gating** below.

## Discourse continuity & response gating

Two local, **no-API** detectors refine the `resolve_category` reuse-vs-reclassify
decision while a prompt is pending.

**Two models, two questions:**

| Detector | Model (local) | Question it answers |
|---|---|---|
| `ResponseGate` (`response_to?`) | cross-encoder `jinaai/jina-reranker-v2-base-multilingual` (via `Reranker`) | Does the reply *answer the assistant's pending prompt*? |
| `DiscourseContinuity` (`topic_shift?`) | bi-encoder `intfloat/multilingual-e5-large` (via `Embedder`) | Did the user *change subject* vs the prior user turn? |

`ResponseGate` ranks the reply against the prompt's context plus a fixed
"different/unrelated" **sentinel**; a context doc winning by a margin ⇒ response,
the sentinel winning ⇒ shift:
- **bounded prompt** (assistant message carried `options`) → rank vs the numbered
  option labels;
- **open-ended prompt** (no options) → rank vs a lane **frame anchor** + the
  **prior user message**, with a service/product **catalog** pre-gate and
  **pronoun resolution** (`DialogueEntities`).
`PendingPromptContext` assembles those inputs from chat state.

### `resolve_category` decision (pending session)

```
resolve_category(message)            [awaiting? && session_category]
   │
   ├─ continuation?(message) ── true ─►  REUSE session_category   (answers the pending prompt)
   │     desk lane:     ConfirmGate.affirmative?
   │     dispatch lane: ConfirmGate.affirmative?  OR  DiscourseContinuity.response_to?
   │                       (ResponseGate cross-encoder)
   │
   └─ false
        │
        ├─ topic_shift?(prior_user, current) ── true ─►
        │       DISCARD ── SessionStore.clear(chat)
        │               └─ close open desk AND dispatch children (status_closed!)
        │       then CategoryClassifier.classify     (fresh flow → new agents)
        │
        └─ else ─►  CategoryClassifier.classify       (re-classify, no cleanup)
```

The `!continuation? && topic_shift?` reset is conservative by construction: a bare
answer ("Alice", "yes", "1") is topically unrelated to the prior user turn, so
`topic_shift?` alone would misfire — but it *is* a response, so `continuation?` is
true and the discard branch is never reached. `prior_status` is snapshotted
**after** `resolve_category` so a discarded session reads as no prior status (it
cannot leak a stale `"confirmation"` into the write gate).

Design rationale + the (long) negative-result investigation that led to the
reranker approach:
[`docs/assistant/discourse_continuity.md`](../../../docs/assistant/discourse_continuity.md),
[`docs/assistant/answer_vs_shift_investigation.md`](../../../docs/assistant/answer_vs_shift_investigation.md).

## Safety invariants

Write tools fire only when **both** of these hold simultaneously:

1. **Prior turn rule** — the parent chat's `ai_session["awaiting"]` was
   `"confirmation"` at the start of the turn (captured before this turn mutates it).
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
| Classification (browser) | In-browser (`transformers.js`) | `Xenova/multilingual-e5-small` | Category + topic-shift predicted in the browser; server trusts a version-matched, valid-category result via `ClientClassification` — skips embed + LLM entirely. Self-hosted from `/models/` + `/ort/` (gitignored, provisioned by `pnpm fetch:model`). Falls back gracefully when model not ready. |
| Classification (primary) | Local (`informers`) | `intfloat/multilingual-e5-large` | Cosine similarity via `CentroidClassifier`; also drives `DiscourseContinuity.topic_shift?`; no API call. Only reached when browser prediction is absent or untrusted. |
| Classification (fallback) | Mistral | `mistral-small-latest` | Structured output via RubyLLM::Schema; only called when centroid confidence is insufficient |
| Response gating | Local (`informers`) | `jinaai/jina-reranker-v2-base-multilingual` | Cross-encoder reranker via `ResponseGate`; decides response-vs-shift against the pending prompt; no API call |
| Dispatch (planner) | DeepSeek | `deepseek-v4-pro` | `assume_model_exists: true`; structured JSON output |
| Actor (executor) | Mistral | `mistral-small-latest` | Tool-use loop, constrained whitelist |
| Desk (meta/lookup/analytics) | DeepSeek | `deepseek-v4-pro` | `assume_model_exists: true`; read-only lane; drives the analytics query builder via the `analyze` tool |

DeepSeek registered via `config/initializers/ruby_llm.rb` (`config.deepseek_api_key`).

## See also

- ReactAgent (experimental single-loop ReAct pipeline, currently wired into
  `ChatChannel` in place of this document's pipeline): `docs/assistant/react-agent-feature.md`.
  Sub-agent delegation now goes through the `ReactAgent::DELEGATES` registry
  (self-contained delegates like Desk, plus recursive `ReactAgent` subclasses
  with depth limit `MAX_DEPTH = 2` and confirmation bubbling) — details in
  `docs/assistant/react-agent-feature.md` §11. The first live recursive
  delegate is `BookingAgent` (`ask_booking`), scheduling a customer's future
  appointments — see `docs/assistant/react-agent-feature.md` §11.2a.
- Frontend (browser) classifier: `docs/assistant/frontend_classifier.md`
- Discourse continuity (topic_shift) design: `docs/assistant/discourse_continuity.md`
- Response-vs-shift reranker investigation: `docs/assistant/answer_vs_shift_investigation.md`
- Analytics query builder design: `docs/superpowers/specs/2026-06-21-deskagent-analytics-query-builder-design.md`
- Analytics query builder plan: `docs/superpowers/plans/2026-06-21-deskagent-analytics-query-builder.md`
- Centroid classifier plan: `docs/superpowers/plans/2026-05-25-centroid-classifier.md`
- Two-agent pipeline spec: `docs/superpowers/specs/2026-05-22-orchestrator-v3-gap-fixes-design.md`
- Original v3 design spec: `docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`
- v3 implementation plan: `docs/superpowers/plans/2026-05-20-care-connect-v3.md`
- ADR 0014: `docs/adr/0014-llm-orchestrator-architecture.md`
- ADR 0013 (superseded): `docs/adr/0013-task-scoped-agent-architecture.md`
- OpenClaude architecture reference: `docs/OPEN_CLAUDE_ARCHITECTURE.md` (Coordinator mode §4)
