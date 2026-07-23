# ReAct Domain Architecture

source: [https://arxiv.org/abs/2210.03629](https://arxiv.org/abs/2210.03629)

`ReAct` is a self-contained Thought → Action → Observation loop framework
(Yao et al., 2022) plus a delegation mechanism that lets one agent call
another as a tool. It owns the loop, the persistence model, and the
human-in-the-loop cascade; the host app owns rendering and the job boundary.
Full design rationale lives in
[`docs/re_act/re_act_specification_v2.md`](../../../docs/re_act/re_act_specification_v2.md)
(§ references below point there).

Concrete agents currently registered on top of the framework — the actual
consumer of this domain today — live in `app/domains/re_act/agents/`:
`AssistantAgent` (root, routes staff requests) delegating to `BookingAgent`,
`SessionAgent`, `ClerkAgent`, and `AnalyticsAgent` (leaves). See **Agent
tree** below.

## Layers

```
lib/re_act/
├── domain/            pure — no IO, no ruby_llm, no ActiveRecord
│   ├── steps/         thought.rb, action.rb, observation.rb, final_answer.rb
│   ├── trajectory.rb        read-model projection + invariants
│   ├── policy.rb             loop guards (max_steps, max_depth, breaker thresholds...)
│   ├── agent_config.rb       name/model/role/elicitation/tools/policy — requires elicitation_prompt
│   ├── run_outcome.rb        Completed | Suspended
│   ├── agent_result.rb       the envelope (status/message/options/**data)
│   ├── failure_breaker.rb    pure — derives failure counts from the trajectory
│   └── ports/                 tool.rb, chat_session.rb, confirmation_gate.rb, tool_context.rb
├── application/
│   ├── run_agent.rb          THE loop — see "The main loop" below
│   ├── apply_decision.rb     approve/deny/answer → stamps the pending marker row
│   ├── envelope_builder.rb   RunOutcome/Failure → AgentResult
│   ├── prompt.rb              ROLE/REASONING/TOOLS/ELICITATION/OUTPUT slot assembly
│   └── contracts/action_contract.rb   dry-validation of LLM-produced tool args
├── infrastructure/
│   ├── llm/acts_as_chat_session.rb    Ports::ChatSession over a Chat record
│   ├── tools/
│   │   ├── ruby_llm_tool_adapter.rb   the per-tool-call enforcement point (halt-based)
│   │   ├── agent_tool.rb              delegation: find_or_spawn, cascade
│   │   └── ask_user_tool.rb           elicitation → awaiting_input
│   ├── signals/redis_fence_signal.rb  the run_at supersession fence
│   ├── gates/suspending_gate.rb       default ConfirmationGate — decide only, never act
│   └── persistence/trajectory_projection.rb
├── agents/
│   ├── base.rb        definition DSL + auto-registration
│   ├── registry.rb    name → definition catalog; lint! (boot/CI contract checks)
│   └── resolver.rb     chat.agent (a class name) → AgentConfig
├── models/            Chat, Message, ToolCall, AIModel — over the shared assistant_chats/* tables
├── jobs/              AgentRunJob, ConfirmationTtlSweeperJob
├── container.rb       dry-container wiring (registry/gate/breaker/session_factory/signal_factory/...)
└── re_act.rb           facade: ReAct.run(chat:, run_at:, message:), ReAct.spawn, ReAct.find_chat, ReAct.compose
```

**Dependency rule:** arrows point inward. `ruby_llm`, Redis, and
ActiveRecord appear only under `infrastructure/`. The domain's only gem
deps are `dry-struct`/`dry-types` (value objects, not IO).

**Write/read split:** `acts_as_chat` (ruby_llm's Rails integration) owns all
writes during `ask`/`complete` — messages, tool calls, tokens are persisted
by the gem automatically. `Trajectory` is a **projection** built from
`chat.messages`; the breaker, budget checks, and prompt context all read
the projection and never write to it.

## Modules

| Module | Responsibility |
|---|---|
| `ReAct::Application::RunAgent` | THE loop. One `call(chat:, run_at:, decision:)` per job execution — see below. |
| `ReAct::Application::Prompt` | Assembles the system prompt from fixed ROLE/REASONING/TOOLS/ELICITATION/OUTPUT slots — never one hand-written blob. |
| `ReAct::Application::ApplyDecision` | Applies a human's approve/deny/answer to the pending marker row during a resume. |
| `ReAct::Application::EnvelopeBuilder` | Turns the loop's `RunOutcome`/`Failure` into the one structured result hash every caller sees. |
| `ReAct::Infrastructure::LLM::ActsAsChatSession` | The LLM boundary. Wires the system prompt, tool adapters, and `tool_success` stamping once per chat; `first_or_continue`/`continue` are the only two ways the loop talks to the model. |
| `ReAct::Infrastructure::Tools::RubyLLMToolAdapter` | Wraps a `Ports::Tool` as a `RubyLLM::Tool`. The actual per-tool-call enforcement point: authorization → gate → breaker → timeout → execute, always ending in `halt`. |
| `ReAct::Infrastructure::Tools::AgentTool` | A whole sub-agent behind the tool port. `find_or_spawn` is idempotent by `spawning_tool_call_id` (resume-descent lands on the right child); failing that, it reuses the specialist's previous `:active` chat across turns unless a topic shift is detected — see **Delegation reuse across turns** below. |
| `ReAct::Infrastructure::Tools::AskUserTool` | The only tool that produces a `Suspended(reason: :awaiting_input)` outcome. |
| `ReAct::Infrastructure::Gates::SuspendingGate` | Default `ConfirmationGate` — pure decision (`:proceed`/`:suspend`), no side effects. |
| `ReAct::Infrastructure::Signals::RedisFenceSignal` | The `run_at` supersession fence + pause/halt intent, one Redis key per root chat. |
| `ReAct::Agents::Base` | Definition DSL (`agent_name`, `role`, `elicitation`, `tool`, `sub_agent`, `policy`) — declaring `agent_name` **is** registering the class. |
| `ReAct::Agents::Registry` | name → class catalog; `lint!` (boot/CI) enforces the elicitation-prompt contract and reserved-param checks, warns on sub-agent cycles. |
| `ReAct::Agents::Resolver` | `chat.agent.constantize.config` — how a resuming job recovers the right `AgentConfig`. |
| `ReAct::Chat` (model) | The persisted aggregate (`acts_as_chat` over `assistant_chats`). `root`, `tree`, `pending_marker`, `close!`. |
| `ReAct::Infrastructure::Persistence::TrajectoryProjection` | `Trajectory.from(chat)` — the read-model projection. Scoped to messages since the current turn's last untagged user message, so a reused specialist chat's (or a multi-turn root's) `action_count`/`failure_streak` don't accumulate across turns. |
| `ReAct::AgentRunJob` | The unit of execution — host-app boundary. `run_at` is stamped at enqueue time and never changes across retries. |
| `ReAct::ConfirmationTtlSweeperJob` | Cron job; deny-by-timeout for trees parked past `policy.confirmation_ttl`. |

## The `query` tool (records-listing)

`ReAct::Tools::Query` (`agents/tools/query.rb`, plus `query/registry.rb`,
`query/resolvers.rb`, `query/spec.rb`, `query/runner.rb`) gives a leaf agent a
read-only, records-listing surface backed by its **own registry** — fully
self-contained inside `ReAct`, zero coupling to `Assistant::Analytics`. The
registry is seeded with five models: `sessions`, `customers`, `providers`,
`orders`, `invoices`. An agent adopts a subset via `Tools::Query.new(models: %w[...])`;
an unknown model key raises at construction, and a call for a model outside
the wired whitelist is a corrective tool_error, not a crash. Registry models are declarative classes (`query/models/*.rb`, DSL in
`query/models/base.rb`): columns are declared once as name→extractor pairs,
and the CSV header, tool description, and projection all derive from that
one map. An agent may adopt a **column-scoped view** by passing an instance
instead of a string — `Tools::Query.new(models:
[Query::Models::Customers.new(columns: %i[code full_name])])` — a
structural capability boundary: the CSV and the description's column list
simply do not contain the unselected columns (filters are not subset —
see the design doc's out-of-scope note). A description-pinning spec keeps
full-column instances byte-identical to the pre-refactor rendering, so
leaf cassettes never re-record for this change.

Person filters
(`customer`, `provider`) take a full/partial name or a `#`-code — never a raw
id — resolved through the same hybrid-search-∪-code lookup the retired
`find_customer`/`find_provider` tools used; `op: "in"` with an array of refs
resolves several people in one call (union of their ids — any unresolvable
ref fails the whole filter rather than silently reading as "no records").
Output is CSV (header from the registry's `columns:`, capped rows, a
truncation/`recorded_at` footer) rather than JSON, to keep multi-row
observations small. Its aggregation twin `Tools::Analyze` owns
aggregates/metrics/group_by — `query` is records-only. Wired consumers:
`SessionAgent` and `BookingAgent` scope to `sessions` (bookings and sessions
are the same `Calendar::Event` rows — booking's dedicated `list_bookings`
tool was retired in favor of `query`), `ClerkAgent` to
`customers`/`providers` (its `find_customer`/`find_provider` point lookups
were retired once the registry gained `phone`/`email` and `next_free_at`
columns — the resolver already shared their hybrid-search semantics), and
`AnalyticsAgent` to all five. `AssistantAgent` (root) carries column-scoped
`customers`/`providers` views for name→code resolution.

The providers rows report a three-valued `availability`: `busy` (owns an
in_session event right now), `off_today` (an absence marker written by
`mark_provider_unavailable` — richer than `Provider::Profile#availability`,
which only knows busy/available), or `available` (neither). The projection
reads preloaded scoped associations (`in_session_events`,
`todays_absences` on `Provider::Profile`) so a full listing costs two
batched queries, not two per row. The remaining specialized read tools
(`find_active_session`, `list_queue`, `list_available_providers`) stay —
each carries data or semantics `query` doesn't (`order_code`, wait times,
working-schedule availability via `available_on`).

## The `analyze` tool (aggregation)

`ReAct::Tools::Analyze` (`agents/tools/analyze.rb`, plus
`analyze/{registry,spec,runner}.rb`) is the query tool's aggregation twin:
read-only counts/sums/averages with group_by dimensions, backed by its own
registry — zero coupling to `Assistant::Analytics` (the delegator it
replaced). Registry models: `orders`, `invoices`, `customers`, `sessions`.
Same composable `Analyze.new(models: %w[...])` whitelist, same person-filter
rules (name or `#`-code via the shared `Query::Resolvers`), same CSV output
discipline. Sessions aggregate under the records twin's default scope
(blocking/marker events never inflate counts or avg_duration); customers are
deliberately unscoped so historical anonymous walk-ins count. `belongs_to`
groups are type-pinned so an Organization-owned queue session can't mislabel
as a provider. `AnalyticsAgent` wires both twins: analyze for aggregates,
query for listings.

## Agent tree (current registrations)

```mermaid
flowchart TD
    A["AssistantAgent (root)<br/>deepseek-v4-pro<br/>tools: ask_user + scoped query · budget 2/run<br/>max_steps 8"] -->|sub_agent| B["BookingAgent<br/>booking / cancel / reschedule<br/>ZERO_BUDGET · max_steps 6"]
    A -->|sub_agent| E["SessionAgent<br/>today's queue, sessions, order upsell,<br/>transfer, busy-provider fallback · ZERO_BUDGET · max_steps 6"]
    A -->|sub_agent| C["ClerkAgent<br/>customer CRUD, provider/service lookup,<br/>provider attendance · ZERO_BUDGET · max_steps 6"]
    A -->|sub_agent| D["AnalyticsAgent<br/>reporting via analyze + query tools<br/>ZERO_BUDGET · max_steps 6"]
```

The root runs `deepseek-v4-pro` (adopted 2026-07-11 after a four-way live
comparison — see the comment above its `model` declaration); the four
leaves stay on mistral models (`mistral-small-latest`, analytics on
`mistral-large-latest`). The root resolves every customer/provider name to
a code ITSELF through a column-scoped query tool
(`customers(code, full_name)`, `providers(code, full_name, availability,
next_free_at)`) before delegating an action — the thin customers view is a
structural capability boundary (no contact columns, so staff lookup
questions must still route to clerk). Clerk keeps creation: a no-match on
an action becomes one clerk delegation to create, then the action proceeds
with the new code.

**Cheaper-model re-test (2026-07-11, same day, against this prompt):**
re-measured `deepseek-v4-flash` and `mistral-small-latest` at the root
(model line swapped temporarily, cassettes discarded after each candidate —
production `deepseek-v4-pro` cassettes untouched) to see whether the new
uniform query-resolution prompt let a cheaper model qualify. Neither did:

| measurement | deepseek-v4-pro | deepseek-v4-flash | mistral-small-latest |
|---|---|---|---|
| ambiguous ask_user | 3/3 | 2/3 | 0/3 |
| booking-name passthrough | 3/3 | 3/3 | 3/3 |
| create-path (clerk-create→queue) | 3/3 | 3/3 | 2/3 |
| restraint (contact-detail→clerk) | 1/1 | 1/1 | 1/1 |
| conflict-flow | 1/1 | 1/1 | 0/1 |

Booking-name passthrough flipped from mistral-small's old 0/4 (see the
four-way comparison note below) to 3/3 — the new uniform "resolve every
name via query" rule has no conditional exception left for it to trip on.
But mistral-small still fails ask_user routing outright (the same
long-standing family trait: it types the question as final-answer text)
and now also fails conflict-flow with a new mode — it calls the gated write
directly (`:awaiting_confirmation`) instead of routing through `ask_user`.
deepseek-v4-flash is close (one soft miss on the ambiguous measurement) but
not clean. Root stays on `deepseek-v4-pro`; see project memory
"mistral-small-prompt-sensitivity" for the full run-by-run detail.

Only `AssistantAgent` carries a real, budgeted elicitation prompt
(`ask_user` tool, budget 2/run). The four leaves use
`ReAct::Elicitation::ZERO_BUDGET` — "never ask; state assumptions in the
final answer" — by deliberate design: human contact is centralized at
exactly one point in the tree (`docs/superpowers/specs/2026-07-06-re-act-assistant-agents-design.md`
§4.1–4.4). A leaf's unresolved ambiguity surfaces as plain text in its
final answer (an Observation to its parent); the root can then relay it via
its own `ask_user` call if it judges the round trip worth it. The mechanism
for a leaf to ask directly exists structurally (`AgentTool`'s suspension
cascade is depth-agnostic — see **Cascade** below) — it's just unused by
current leaf configs.

`SessionAgent` and `BookingAgent` split "session" by *when*, not by name —
`SessionAgent` owns today's walk-in queue only (queue/start/finish/cancel/
transfer a queued customer, adding items to an open order, checking a
customer's active session); a future appointment referred to as a
"session" is `BookingAgent`'s. `ClerkAgent` additionally owns provider
attendance (`mark_provider_late`/`mark_provider_unavailable`) alongside its
original customer-record and lookup duties — folded in rather than given
its own agent, since it already owns provider lookups.

**Busy-provider fallback** is a concrete instance of the ambiguity-surfacing
pattern above, not a separate mechanism. `ClerkAgent`'s provider lookup
(query's `providers` rows) always carries `availability`/`next_free_at`;
the root catches a `busy` or `off_today` report (or
`SessionAgent`'s own conflict report) *before* attempting the write, delegates
once more to `SessionAgent`'s `list_available_providers` to learn who's
actually free, then confirms the specific alternative via its own `ask_user`
— `SessionAgent` itself never asks (`ZERO_BUDGET`), it only supplies the
data the root's question needs. The fallback is scoped to starting a
session right now: queueing or transferring a customer behind a busy
provider is normal queue behavior (no conflict, no ask), and
`BookingAgent` resolves its own future-appointment conflicts by finding an
alternate slot — the root never runs these steps for either.

## The main loop (`ReAct::Application::RunAgent`)

`RunAgent#call` is the single entry point for root runs, resumes, and
delegation re-entries alike. `#run` does the once-per-call setup, `#advance`
is the actual loop:

```ruby
def advance(chat, config, signal)
  chat.running!
  session = session_factory.call(chat, config:, gate:, signal:)
  yield session.first_or_continue        # ask(goal) on a fresh chat, else complete

  loop do
    trajectory = projection.from(chat)    # re-project chat.messages EVERY iteration

    case signal.status                                        # ① fence + pause/halt intent
    in :superseded then return exit_superseded(chat)           #   no state writes
    in :halt then chat.halted!; return Failure[:interrupted, "halted"]
    in :pause then return pause_outcome(chat)
    in :run then nil
    end

    return complete!(chat) if trajectory.finished?

    yield check_budget(trajectory, config.policy)               # ② max_steps
    yield breaker.check_run(trajectory, config.policy)          # ③ run-level circuit

    case chat.reload.status.to_s                                # ④+⑤ set by the adapter mid-heartbeat
    in "awaiting_confirmation" | "awaiting_input"
      return suspended(chat, chat.status.to_sym, pending: chat)
    in "blocked"
      return blocked_outcome(chat)                              #   a descendant suspended
    else nil
    end

    yield session.continue                                      # the heartbeat: one more turn
  end
end
```

(`app/domains/re_act/services/application/run_agent.rb:49`)

**Why a loop at all, when `acts_as_chat`'s own `ask` auto-continues until
the model stops?** Because `RunAgent` needs a checkpoint *between every tool
call*, not just at the end. It gets that by reclaiming control via
ruby_llm's tool **halt**: every `RubyLLMToolAdapter#execute` call ends in
`halt(...)` instead of letting the model auto-continue, so control returns
here after each tool call, not just after the whole run.

```mermaid
flowchart TD
    start(["AgentRunJob#perform<br/>chat_id, run_at, decision?"]) --> open{root chat closed?}
    open -->|yes| closed["refuse — envelope :closed<br/>no state writes"]
    open -->|no| fence{fence CAS<br/>run_at newest?}
    fence -->|stale delivery| sup["exit superseded<br/>no state writes"]
    fence -->|acquired| depth{depth within max_depth?}
    depth -->|no| fdepth["Failure max_depth"]
    depth -->|yes| dec{decision present?}
    dec -->|yes| route["route decision down tree via spawning_tool_call<br/>approve: frozen args / deny: observation"]
    route --> running
    dec -->|no| running["chat.running!"]
    running --> first["session.first_or_continue<br/>ask(goal) or complete"]
    first --> proj["project trajectory from chat.messages"]
    proj --> sig{signal.status}
    sig -->|superseded| sup
    sig -->|halt| halt["chat.halted!<br/>Failure interrupted"]
    sig -->|pause| pause["chat.paused!<br/>Suspended :paused"]
    sig -->|run| fin{FinalAnswer reached?}
    fin -->|yes| done["chat.completed!<br/>envelope :completed"]
    fin -->|no| budget{action_count under max_steps?}
    budget -->|no| fsteps["Failure max_steps"]
    budget -->|yes| brk{failure streak under max_consecutive_failures?}
    brk -->|no| circuit["chat.failed!<br/>Failure circuit_open"]
    brk -->|yes| st{chat.status after heartbeat}
    st -->|awaiting_confirmation<br/>or awaiting_input| susp["Suspended envelope<br/>options + pending data<br/>job dies, tree parked in DB"]
    st -->|blocked| casc["Suspended cascades upward<br/>ancestor also returns Suspended"]
    st -->|running| beat["session.continue — one heartbeat:<br/>Thought, tool call, ToolContext,<br/>allowed? → gate → breaker → run/suspend, HALT"]
    beat --> proj
```

(source: [`docs/re_act/re_act_main_loop.mermaid`](../../../docs/re_act/re_act_main_loop.mermaid))

### How Observation gets injected into the next iteration

There's no explicit "inject observation" step anywhere in `RunAgent` — it's
implicit in how `acts_as_chat` and `Trajectory` work together:

1. `session.continue` calls `@chat.complete` (`ActsAsChatSession#continue`,
   `acts_as_chat_session.rb:37`). `RubyLLMToolAdapter#execute` runs the
   tool and ends with `halt(payload)` — ruby_llm persists that halt content
   as a `role: "tool"` message on the chat **and returns control to the
   caller of `complete`**, i.e. back into `RunAgent`'s loop, rather than
   auto-feeding the tool result back to the model itself.
2. `ActsAsChatSession`'s `on_end_message` callback (`stamp_tool_success`)
   then stamps that same freshly-persisted `:tool` row's `tool_success`
   column (true/false/left-`nil` for a marker) from the adapter's
   `on_outcome` callback queue.
3. Back in `RunAgent`, the loop's very next statement is
   `trajectory = projection.from(chat)` — `TrajectoryProjection.from(chat)`
   re-reads **all** of `chat.messages` in order and maps the persisted
   `:tool` row (with its now-stamped `tool_success`) into a domain
   `Observation(success:)` step.
4. The *next* `session.continue` calls `@chat.complete` again. This is
   plain `acts_as_chat`/ruby_llm behavior: `complete` re-sends the full
   message history — including that tool-role message — to the LLM
   provider as the conversation-so-far. The model's next Thought is
   therefore generated with the Observation already in context.

So "injecting the observation into the next iteration" is really: **the gem
persists it as a normal message row, and `chat.complete` always resends
full history.** `RunAgent` itself never edits message content — it only
reads the projected trajectory to decide whether to keep looping
(`check_budget`, `breaker.check_run`) or stop (`trajectory.finished?`,
suspension statuses).

Error observations follow the identical path: `RubyLLMToolAdapter#execute`
calls `failure_halt(message)` (not an exception) for a recoverable tool
error, an authorization denial, a per-tool breaker trip, or a timeout — the
adapter's job is to turn everything that isn't a hard abort into more
`halt` content, which becomes exactly the same kind of `:tool` message,
projected the same way, resent the same way. This is the ReAct paper's
closed feedback loop in practice: the model reads its own failures as
information, not as crashes.

## The confirmation gate

**When, precisely:** after the model *decides* to call a tool (the
assistant message + `ToolCall` row are already persisted — the decision is
durable and auditable) but before anything runs. The gate check is
`RubyLLMToolAdapter#execute`'s very first branch after authorization:

```ruby
def execute(**args)
  return marker_halt("superseded — standing down") if @signal.status == :superseded
  return failure_halt("not authorized for tool '#{name}'") unless @port.allowed?(tool_context)
  return failure_halt(ask_budget_message) if ask_budget_spent?      # ← elicitation budget
  if (preflight_error = preflight_error_for(args))                  # ← pre-park validation
    return failure_halt(preflight_error)
  end
  return suspend_halt if suspend?(args)                 # ← the gate check
  if breaker_open?
    return failure_halt("tool '#{name}' disabled after repeated failures — use another approach")
  end

  run_validated(args)
end
```

(`ruby_llm_tool_adapter.rb:41`)

**Preflight — a human never confirms garbage.** Before the gate can park a
confirmable tool, the adapter calls the port's read-only
`preflight(string_keyed_args)` (`Ports::Tool#preflight`, default `nil`).
Each confirmable tool mirrors its own `#call` early guards there — a code
that resolves to no record, a non-tentative booking, an invalid absence
reason — and a non-nil message becomes an immediate error observation
instead of a suspension: the model self-corrects in the same turn, and the
staff member is only ever asked to approve arguments that can actually
execute. (Live recordings caught mistral-small gating on invented codes
like `booking_code: "Qabc123"` — the schema example — which burned a human
confirmation on an approve that could only fail.) Deliberately *live*
state, like a provider being busy right now, is NOT preflighted: it can
change between park and approve, and `#call` still validates everything on
approve, so preflight drift degrades to the old behavior, never to a bad
write.

**Ask budget — enforced, not just prompted.** `Policy#ask_budget` (default
2) caps how many times an elicitation tool (`AskUserTool#elicitation?`) can
suspend per run; the count is `Trajectory#action_count_for("ask_user")`
over the current turn's steps, so answered and pending questions both
spend it. Past the budget the adapter returns an explicit "proceed with a
stated assumption" error observation instead of parking — the elicitation
prompt's "at most 2 questions per run" line is now a mechanical guarantee,
and an ask-loop can no longer ride `max_steps` all the way down.

`suspend?` builds a domain `Action` and asks `SuspendingGate#decision`
(`suspending_gate.rb:9`) — a **pure** decision, no side effects:

```ruby
def decision(action:, tool:, policy:)
  case policy.confirmation_mode
  when :never then :proceed
  when :all_actions then :suspend
  else tool.confirmable? ? :suspend : :proceed
  end
end
```

`:suspend` ⇒ `suspend_halt` flips the chat to `awaiting_confirmation!` and
halts with a marker message — **nothing executes**. The loop's checkpoint
④/⑤ (`chat.reload.status.to_s` matching `"awaiting_confirmation"`) then
returns a `Suspended` outcome up through every ancestor. The job dies; the
whole tree is parked in Postgres. Resuming is a fresh `AgentRunJob` call
with `decision: "approve"` or `"deny"` — `ApplyDecision#approve`
(`apply_decision.rb:62`) re-checks `allowed?` (a permission revoked while
parked still blocks) and then executes the **frozen** `ToolCall` args
directly — the model is never re-invoked between approval and execution, so
approved arguments can't drift.

## Cascade — delegation suspension bubbling to the root

`AgentTool#call` (`agent_tool.rb:43`) runs a whole child chat via
`RunAgent` and passes a child `Suspended` outcome straight through
unwrapped:

```ruby
case runner.call(chat: child, run_at: context.run_at, decision:)
in Success(Domain::RunOutcome::Completed) then Success(marshal(child))
in Success(Domain::RunOutcome::Suspended => outcome) then Success(outcome)
in Failure[reason, message] then Failure[:tool_error, "sub-agent failed (#{reason}): #{message}"]
end
```

The adapter's `propagate_halt` (`ruby_llm_tool_adapter.rb:131`) then flips
*this* chat to `blocked!` (or `awaiting_input!` if the suspension is this
chat's own) — a child's hard failure becomes an Observation (the model
replans), but a child's *suspension* is an unfinished action, not feedback,
so it never becomes an Observation; it cascades. `RunAgent#blocked_outcome`
walks `chat.tree.find { PENDING_STATUSES.include?(...) }` — a **tree-wide**
search, not depth-limited — so a suspension at any depth surfaces
identically at the root. Resuming replays the same delegation path:
`AgentTool#find_or_spawn` is idempotent by `spawning_tool_call_id`, so the
resume descent lands on the exact same child instead of spawning a
duplicate.

```mermaid
sequenceDiagram
    autonumber
    actor Human as Human (chat.user)
    participant Job as AgentRunJob
    participant Redis as Redis fence
    participant Root as orchestrator (root chat)
    participant Ops as ops_agent (child chat)
    participant DB as db_worker (grandchild chat)

    Job->>Redis: CAS run_at
    Note over Root: closed? check first — a closed<br/>tree refuses with no writes
    Job->>Root: advance
    Root->>Ops: delegate goal (AgentTool spawns child, user copied down)
    Ops->>DB: delegate goal
    DB->>DB: allowed?(context) passes, then gate fires on archive_records
    Note over DB: status = awaiting_confirmation<br/>ToolCall persisted, args frozen,<br/>nothing executed
    DB-->>Ops: Suspended (cascade, not an observation)
    Note over Ops: status = blocked
    Ops-->>Root: Suspended (cascade)
    Note over Root: status = blocked
    Root-->>Job: envelope awaiting_confirmation<br/>chat_id=root, pending_chat_id, chain, options
    Job-->>Human: approval card (approve / deny)
    Note over Job,Root: job dies — tree parked entirely in Postgres<br/>(user may close! here → resume refused later)

    Human->>Job: enqueue resume: decision=approve, fresh run_at
    Job->>Redis: CAS new run_at (zombie jobs fenced out)
    Job->>Root: route_decision (root not closed)
    Root->>Ops: find existing child by spawning_tool_call
    Note over Ops: blocked -> running
    Ops->>DB: find existing child by spawning_tool_call
    Note over DB: awaiting_confirmation -> running
    DB->>DB: allowed?(context) RE-CHECKED, then<br/>execute frozen ToolCall directly<br/>(deny would inject denial observation instead)
    DB-->>Ops: envelope completed -> parent tool result (observation)
    Ops-->>Root: envelope completed -> parent tool result (observation)
    Root-->>Job: envelope completed
```

(source: [`docs/re_act/confirmation_cascade.mermaid`](../../../docs/re_act/confirmation_cascade.mermaid))

`ask_user` (`ask_user_tool.rb`) rides the identical cascade — it just
returns `Suspended(reason: :awaiting_input)` directly from `#call` instead
of the gate producing it, so any agent with an `AskUserTool` (today, only
`AssistantAgent`) can suspend a whole tree the same way a nested gate does.

## Delegation reuse across turns

Before this, every delegation to a specialist spawned a brand-new child
chat — a fresh conversation with no memory of any earlier delegation to
that same specialist, even one from earlier in the same parent chat.
`AgentTool#find_or_spawn` (`agent_tool.rb:78`) now reuses a specialist's
previous chat when the delegating chat's own subject hasn't moved on,
mirroring the v3 orchestrator's `Assistant::ReactAgent::StepChat` lifecycle
for this tree's specialist chats:

```ruby
def find_or_spawn(context, goal, definition)
  existing = Chat.find_by(spawning_tool_call_id: context.tool_call.id)
  return existing if existing                       # resume-descent — unaffected by any of this

  ensure_sequential!(context.chat)

  previous = previous_active_child(context.chat, definition.name)
  return reuse(previous, context, goal) if previous && !topic_shifted?(context.chat)

  previous&.close!
  spawn(context, goal, definition)
end
```

(`app/domains/re_act/services/infrastructure/tools/agent_tool.rb:78`)

- **Idempotency by `spawning_tool_call_id` still comes first** and is
  untouched — a resume/descent replay always lands on the exact existing
  child, same as before.
- **Reuse candidate:** the specialist's most recent child chat left
  `:active` (see the state machine above) by a prior delegation.
- **Topic shift check:** `topic_shifted?` compares the *delegating* chat's
  own last two real user turns (not the specialist's goal text, which is an
  LLM-composed artifact that can reword an identically-topical request) via
  `Assistant::DiscourseContinuity.topic_shift?` — an embedding-only
  bi-encoder comparison, no LLM call, so it's deterministic for fixed input
  text. Fewer than two user turns on record (e.g. two delegations to the
  same specialist within a single staff turn) defaults to continuation.
- **Reuse** (`#reuse`) updates the existing chat's `goal` and
  `spawning_tool_call` for the new turn, persists that goal as a plain
  `role: "user"` message (mirroring `ReAct.run`'s `persist_plain_message`
  for the root — see below), and leaves the rest of the message history
  untouched — that continuity, including whatever the specialist already
  knows (codes it looked up, decisions it made), is the entire point.
- **No reuse:** the stale `:active` child is closed and a fresh one spawned,
  identical to the original no-continuity behavior.

Two supporting fixes make reuse safe rather than just possible:

- **`TrajectoryProjection` scopes to the current turn** — messages since
  the reused chat's last *untagged* user message (`ReAct::Message.untagged`,
  i.e. excluding `kind: "decision"`/`"confirmation"` rows) — so a reused
  chat's `action_count`/`failure_streak` don't accumulate across every turn
  it's ever been asked, only the current one. Without this, a chat reused
  for a second or third turn would hit `policy.max_steps` immediately even
  though each individual turn's own reasoning fit comfortably within budget.
  This also fixes a latent version of the same bug for the pre-existing
  multi-turn root chat pattern (`console_chat.rb`'s `ask`, which already
  re-asks the same root chat across separate staff turns).
- **`AgentTool#reuse` persists the new goal as a message itself**, rather
  than leaving `ActsAsChatSession#fresh?` to infer "the goal changed" from a
  content comparison against the (possibly stale) `chat.goal` column. An
  earlier version of this feature tried the comparison approach instead —
  it broke for the ROOT chat's own pre-existing multi-turn pattern
  (`ReAct.run`'s `persist_plain_message`), because a root chat's `goal`
  column is set once at `ReAct.spawn` and never updated: comparing the
  latest user message against that frozen goal stayed true (mismatched)
  forever after turn one, so every later turn re-asked the ORIGINAL goal
  as a duplicate message alongside the real new one — occasionally letting
  the model try to act on both in the same turn (caught by a smoke test:
  starting a second customer's session while the stale re-ask of the first
  customer's original goal was still sitting in context led the model to
  fire two competing `session` delegations in one turn, tripping
  `ensure_sequential!`/`ConcurrentDelegation`). Symmetric responsibility
  fixes it cleanly: whoever adds a new turn — `ReAct.run` for the root,
  `AgentTool#reuse` for a specialist — persists that turn's message
  itself, so `ActsAsChatSession#fresh?` only ever needs to ask "has
  anything been asked yet at all" (`@chat.messages.where(role: "user").none?`).

A structural gap surfaced while validating this end-to-end: `find_active_session`
(session lookup) never returned an order's `order_code`, so whenever
continuity *didn't* apply (a genuine topic shift) the model had no
deterministic way to recover it for a later `add_item_to_order` call and
would hallucinate one. Fixed at the source — `find_active_session` now
returns `order_code` alongside `session_code` — rather than by tuning the
reuse heuristic.

## Chat status state machine

```mermaid
stateDiagram-v2
    [*] --> pending
    pending --> running: job starts (chat open, fence acquired)

    running --> completed: FinalAnswer reached
    running --> failed: llm_error / circuit_open / max_steps / max_depth
    running --> halted: signal halt
    running --> paused: signal pause
    running --> awaiting_confirmation: gate fires on confirmable tool
    running --> awaiting_input: ask_user elicitation
    running --> blocked: a descendant suspended (cascade)

    awaiting_confirmation --> running: resume with approve or deny
    awaiting_input --> running: resume with answer
    paused --> running: resume (fresh run_at)
    blocked --> running: descendant resolved, descent passes through

    blocked --> failed: confirmation_ttl expired (deny-by-timeout)
    blocked --> halted: halt sweep on parked tree

    awaiting_confirmation --> closed: chat.close! (host or user)
    awaiting_input --> closed: chat.close!
    paused --> closed: chat.close!
    blocked --> closed: chat.close! (root closes whole parked tree)

    completed --> active: AgentTool overrides a delegated child
    active --> running: AgentTool#find_or_spawn reuses it (no topic shift)
    active --> closed: topic shift detected, or chat.close!

    completed --> [*]
    failed --> [*]
    halted --> [*]
    closed --> [*]
```

`active` is delegation-only: `AgentTool#call` (`agent_tool.rb:55`) flips a
just-completed *delegated child* to `active` right after `RunAgent`
finishes it — `RunAgent` itself never sets this, and root chats never enter
it. It marks the child reusable across turns instead of terminal; the next
delegation to that same specialist reuses it (`AgentTool#find_or_spawn`)
unless `Assistant::DiscourseContinuity.topic_shift?` (bi-encoder, no LLM
call — compares the delegating chat's last two user turns) says the
subject moved on, in which case it's closed and a fresh child is spawned
instead. See **Delegation reuse across turns** above.

(source: [`docs/re_act/chat_status_state_machine.mermaid`](../../../docs/re_act/chat_status_state_machine.mermaid))

## Multi-task host scheduler (`ReAct::Task`, `ReAct::TaskScheduler`)

A staff member's chat surface can hold several independent requests in
flight at once — start Neil's session (parked on a confirmation), queue
Mark, ask about Bob's booking — without the next unrelated message being
force-fed to a parked confirmation as its answer (the bug this replaces:
"queue Mark" mis-read as a denial of Neil's pending confirmation). **Each
task is an ordinary `AssistantAgent` root chat.** The "manager" is a
deterministic host scheduler, not an LLM, so `RunAgent`, the fence, and
cascade are completely unchanged — parking one task's tree never touches
another's, because they are separate chat trees with separate `run_at`
fences.

### `ReAct::Task` — a thin reference, not a copy of chat state

`ReAct::Task` (`app/domains/re_act/models/task.rb`) is a tenant-scoped row
— same per-tenant table pattern as every other ReAct model — with
`belongs_to :root_chat, class_name: "ReAct::Chat"`, a display `label`, and
an enum `status` (`active`/`parked`/`done`/`cancelled`, default `:active`).
A unique index on `root_chat_id` enforces exactly one `Task` per root chat.
`status` **mirrors** the chat's real ReAct status — written by the
scheduler after every run (`#record_outcome`, below) — so **the chat, not
the Task row, is the routing source of truth**; `Task` exists for display
(`label`) and recency ordering (the `.open` scope: `active`+`parked`,
`updated_at desc, id desc`).

### `ReAct::TaskScheduler#route` — routing decision, per message

```ruby
def route(message)
  focused = open_tasks.first
  return spawn_task(message) if focused.nil? || close_if_stale!(focused)

  if parked?(focused.root_chat)
    return Routing.new(task: touch(focused), chat: focused.root_chat) if answers?(message, focused.root_chat)

    return spawn_task(message) # interruption of a parked task → a new parallel task
  end

  Routing.new(task: touch(focused), chat: focused.root_chat) # idle/active focused → continue it
end
```

(`app/domains/re_act/services/task_scheduler.rb:38`)

- **Focused task** = the account's most-recently-active open (`active` or
  `parked`) `Task` — recency, not an explicit pointer. `close_if_stale!`
  closes (and cancels) a focused task whose chat has had no message in
  `IDLE_AFTER` (6 hours), rolling it over to a fresh task.
- **No focused task, or it's stale** → `spawn_task`: a brand-new
  `AssistantAgent` root chat (`ReAct.spawn`) plus its `Task` row, labelled
  from the message text (truncated to 80 chars).
- **Focused task is parked** (`parked?` — its root is
  `awaiting_confirmation`/`awaiting_input`, or `blocked` with a pending
  descendant somewhere in `chat.tree`) — this is the fork that fixes the
  original bug:
  - `#answers?(message, chat)` → route to the focused chat as a
    decision/answer. Anchored `AFFIRMATIVE`/`NEGATIVE` regexes (mirroring
    `ChatJob`'s own `AFFIRMATIVE`; bare "cancel"/"stop" are deliberately
    **excluded** from `NEGATIVE` because they're request verbs in this
    domain, not denials) short-circuit first; otherwise
    `Infrastructure::ResponseGate.response_to_options?(message,
    option_labels)` — the pending chat's actual options (`Approve`/`Deny`
    for a confirmation, or the `ask_user` tool's own `options` argument for
    an `awaiting_input` chat).
  - Otherwise → `spawn_task(message)`: a genuinely new, unrelated request
    is never routed to the parked chat, so it can never be mis-read as a
    denial of it. It becomes a new parallel task; the interrupted one stays
    parked untouched.
- **Focused task is active/idle (not parked)** → continue it (the ordinary
  single-task path, unchanged in effect).

`#record_outcome(task:, envelope:)` mirrors the run's outcome onto
`task.status` after `ReAct.run` returns: `:completed` → `done`;
`:halted`/`:closed`/`:failed` → `cancelled`; `:awaiting_confirmation`/
`:awaiting_input` → `parked` (refreshing `label` to the envelope's message,
so the task list reads the pending prompt itself); anything else →
`active`. A `:superseded` envelope is a no-op, so a stale/fenced-out
delivery can never clobber a status a newer dispatch already wrote.

**Discrepancy vs. the design spec:** the spec (§3, steps 2 and 4) describes
the scheduler also (a) resolving explicit task selection — `resume <n>` or
a tapped task in the UI — and (b) when the focused task doesn't claim an
interrupting message, ranking it against *every other* parked task's
pending prompt via the reranker, switching focus to a clear winner before
falling back to spawning a new task. **Neither is implemented.** The actual
`#route` only ever checks the single focused task; a non-answer while
parked always spawns a brand-new task regardless of whether another parked
task was the real target. Likewise, `ChatJob`'s `resume?`/`RESUME` handles
only a bare `resume`/`retry`/`continue` — there is no numeric or
tapped-task variant; `resume_focused_parked` always targets the **oldest**
parked task for the account, not a staff-selected one.

### `ChatJob` wiring

- **`backfill_legacy_task(account)`** adopts a chat engaged before this
  feature existed (found via the pre-scheduler
  `ReAct::AssistantAgent.find_chat`) into the `Task` table via
  `create_or_find_by!(root_chat_id:)` — race-safe under the unique index,
  a no-op once a chat already has a `Task`. Runs at the top of
  `run_scheduled_turn`, ahead of `TaskScheduler#route`, so `#route` never
  sees an untracked engaged chat.
- **`run_scheduled_turn`**: `backfill_legacy_task` → `TaskScheduler#route`
  → `normalize_decision` (unchanged: hold-to-confirm `"yes"` → `"approve"`
  rewrite) → `ReAct.run` → `scheduler.record_outcome` → `broadcast_outcome`
  → `clear_fence`.
- A `:completed` reply's broadcast content now also carries **`tasks`**
  (`open_tasks_payload` — `id`/`label`/`status` for every open `Task` on the
  account, ordered **oldest-first** so the first parked row lines up with the
  task `resume` picks up; the shared `open` scope stays newest-first for the
  scheduler's `focused`) and a one-shot **`reminder`** (`reminder_for`) naming
  any *other* still-parked tasks by label ("You still have a task waiting:
  *start Neil's session*. Reply "resume" to pick it up.") — composed
  mechanically from `Task#label`, no LLM involved. `final_reply_for` gathers
  these plus any analytics `charts` via **`reply_extras`** and stashes them
  onto the reply message's `content_raw` through **`persist_reply_extras!`**
  (the generalization of the old `persist_charts!`), so the pinned nudge the
  frontend gates to the last reply survives a page reload too —
  `Assistant::Message#reply_content` surfaces any of
  `charts`/`tasks`/`reminder` from `content_raw`, not just charts.
- **Client (`ParkedTasks.jsx`, gated to the last reply in `AIMessage.jsx`):**
  a single amber sentence — *"N task(s) waiting: ‹label›"* — surfacing only the
  first (oldest, `resume`-target) task, while the count still reflects every
  waiting task so staff know more are queued. Its **Hold to Resume** control
  reuses the yes/no bubble's hold-to-confirm gesture (`useHoldGesture` —
  press-and-hold, progress fill), sending bare `"resume"` over the same `ask`
  seam. The nudge shares one flex column with the bubble, so it is
  width-matched to the message above it.
- **`resume?`** (bare `resume`/`retry`/`continue`, anchored — mirrors
  `RESET`'s anchoring rationale) routes to **`resume_focused_parked`**
  instead of running the engine: it picks the **oldest** parked `Task` for
  the account (`order(:updated_at, :id).first`), `touch`es it (so it
  becomes the scheduler's next `open.first`), and re-broadcasts its
  already-stored suspension prompt/options directly from the chat's
  persisted `confirmation` message — no engine re-run, since a parked chat
  has no supported no-decision resume.

### Detector port — `ReAct::Infrastructure::Reranker` / `ResponseGate`

Deliberate, self-contained copies of `Assistant::Reranker` /
`Assistant::ResponseGate`'s **bounded-options path only** (the open-ended
prompt/pronoun/catalog machinery is dropped — confirmations and asks here
always have fixed option labels), so the ReAct domain gains no new
`Assistant::` dependency beyond the pre-existing `Assistant::ChatChannel`.
`Reranker.rank` wraps the local `informers` `jina-reranker-v2-base-multilingual`
pipeline — no API call, no cost. `ResponseGate.response_to_options?` ranks
the reply against the option labels plus a fixed `SENTINEL` ("a different
or unrelated task"); the reply counts as answering the options only if the
top-ranked entry isn't the sentinel and beats it by `MARGIN` (0.03). On
`Reranker::Error`, the safe default is `true` — treat the message as a
response to the focused task rather than silently spawning a rogue new one
or dropping the pending prompt.

### Why the engine needs no changes

Each task-chat is an ordinary `AssistantAgent` tree exactly as before; the
scheduler only decides which chat a message is driven against.
`ReAct.run`, `RunAgent`, the `run_at` fence, and the confirmation cascade
all keep their current semantics unchanged — the scheduler never reaches
inside a tree, it only picks the tree and reads its status.

```mermaid
flowchart TD
    msg([incoming staff message]) --> foc{focused task?<br/>most-recent open Task}
    foc -->|none, or idle > 6h| spawn1["spawn_task<br/>new AssistantAgent root + Task"]
    foc -->|found| parked{focused chat parked?<br/>awaiting_confirmation/input<br/>or blocked w/ pending descendant}
    parked -->|no — active/idle| continue["route to focused chat<br/>(ordinary single-task path)"]
    parked -->|yes| ans{"answers?<br/>AFFIRMATIVE/NEGATIVE regex,<br/>else ResponseGate.response_to_options?"}
    ans -->|yes| decision["route to focused chat<br/>as decision/answer"]
    ans -->|no| spawn2["spawn_task<br/>interruption → new parallel task<br/>(focused task stays parked, untouched)"]
```

## The result envelope

Every run — root or delegated — returns one hash via `EnvelopeBuilder`:
`{status:, message:, options:, **data}`.

| status | resumable? | typical `data` |
|---|---|---|
| `completed` | no (terminal) | `chat_id`, agent-declared output fields |
| `failed` | no (terminal) | `reason` (`:llm_error`/`:circuit_open`/`:max_steps`/`:max_depth`), `details` |
| `awaiting_confirmation` | yes | `chat_id`, `pending_chat_id`, `chain`, `pending_tool`, `pending_args` |
| `awaiting_input` | yes | `chat_id`, `pending_chat_id`, `chain`, `question` |
| `paused` | yes | `chat_id` |
| `halted` | no (terminal) | `chat_id`; `reason: :superseded` when fenced out |
| `closed` | no (terminal) | `chat_id` — a run/resume targeting a closed chat, or the host's own close acknowledgement |

(`blocked` is a *chat* status only — the envelope always speaks from the
root's perspective, per `EnvelopeBuilder#suspended`.)

`options` holds the framework's fixed choices (Approve/Deny, Resume/Cancel)
or, for `awaiting_input`, the model-proposed ask_user options — capped at
render time to `EnvelopeBuilder::MAX_INPUT_OPTIONS` (4), since nothing
enforces the ask_user schema's "at most 4" when the model exceeds it;
truncated choices stay reachable through free text, which every elicitation
prompt allows.

## Live UI streaming (host)

`ReAct::ChatJob` — the host, not the engine — pushes turn-by-turn progress to
the chat UI over `Assistant::ChatChannel` (scoped to `Organization.current`).
Three broadcasts, all host-owned, in the sequence the UI expects
(`thinking: true` from `ChatChannel#ask` precedes them all):

- **User echo.** The UI's first expected reply of a turn is its own message
  echoed back as `{reply: {role: "user", text, …}}` — that event clears the
  "sending…" bubble (`CareAppContext` keys on `reply.role == "user"`) and
  appends the user turn to history. On the Assistant path `Assistant::Message`
  does this via its `after_create` broadcast; `ReAct::Message` has no broadcast
  callbacks by design, so `broadcast_user_echo` fires at the top of `perform` —
  before `normalize_decision`, so staff see what they typed ("yes"), not the
  canonical `"approve"` it becomes. The echo is optimistic (`id: nil`, host
  timestamps); the persisted row (`persist_plain_message` / `record_decision`)
  backs it on reload.
- **Ephemeral per-turn trace.** `RunAgent#emit` hands the job's `on_turn`
  block the turn's cumulative trajectory steps (`projection.from(chat).steps`);
  the block serialises them to neutral hashes (`trace_entry`) and broadcasts
  `{reply: {role: "assistant", content: {status: :ephemeral, steps: […]}}}`.
  `FinalAnswer` is excluded. The frontend routes `content.status ==
  "ephemeral"` to a live preview and never appends it to history, so the trace
  is broadcast-only — it grows as the run progresses and is cleared by the next
  non-ephemeral reply.
- **Run outcome.** After `ReAct.run` returns, `broadcast_outcome` always stops
  the "thinking…" spinner (`thinking: false`) and then, by `envelope[:status]`:
  - `:completed` with a `message` → the final answer as a normal (non-ephemeral)
    `{reply: {…, text: envelope[:message]}}`, which clears the trace and lands in
    the conversation.
  - `:awaiting_confirmation` / `:awaiting_input` → the suspension prompt as a
    non-ephemeral `{reply: {…, content: {options}, text}}`. `content.options`
    drives the frontend's existing affordances: confirm options are remapped to
    `yes`/`no` values (labels stay Approve/Deny) so the hold-to-confirm gesture
    fires; ask_user passes the model's options through. The prompt clears the
    trace and appends. Reload serves the persisted `record_suspension` text (no
    buttons — accepted asymmetry). `paused` is not surfaced (the engine can't
    resolve a paused resume) and takes the clear path.
  - anything else (`:failed`/`:halted`/`:closed`, or completed without a message)
    → `{thinking: false, clear_trace: true}`, which just clears the lingering
    trace, no bubble.

The engine owns the domain `Step` structs and emits/consumes the canonical
decision `"approve"`; the host owns the wire serialisation both ways. Because
the hold-to-confirm gesture sends `"yes"`, `ChatJob#normalize_decision` rewrites
an affirmative reply (anchored regex) to `"approve"` while a confirmation is
pending — whether the gate parked the root itself (`awaiting_confirmation`) or
a delegated descendant, which leaves the root `blocked` while the child holds
`awaiting_confirmation` (`pending_confirmation?` mirrors
`RunAgent#pending_descendant`; the envelope surfaces the child's status either
way, so the UI shows Approve/Deny for both). Without the blocked branch, a
delegated "yes" reached `ApplyDecision` untranslated and was stamped as a
denial (`User denied: … — yes`), which the sub-agent then rationalised in its
next turn. The engine's strict, regex-only confirmation semantics stay
untouched. `awaiting_input` answers are free text and pass through.

### Chart attachment (analytics delegations)

A `:completed` reply's `content.charts` is populated only when the turn
delegated to `AnalyticsAgent`. `ChatJob#charts_for` finds the analytics
sub-chat(s) the root's *current* turn spawned — `#analytics_chats_this_turn`
resolves each `"analytics"`-named tool call on the root (scoped to the
turn's boundary: messages at-or-after the root's own last untagged user
message, so an earlier turn's delegation never resurfaces its chart on a
later, unrelated turn) to its child chat via `spawning_tool_call_id`, the
same lookup `AgentTool#find_or_spawn` itself uses. For each resolved chat,
`ReAct::ChartDeriver`/`ReAct::ChartBuilder` (`app/domains/re_act/charts/`)
turn its `analyze` tool-call arguments into chart data — **never trusting
the model's own numbers**: every figure is recomputed server-side via
`Tools::Analyze::Registry`/`Spec`/`Runner`, the same aggregation path the
tool call itself ran through. The result is attached to the broadcast
reply in the shape `AnalyticsChart.jsx` (host UI, unmodified) renders. A
chart-build failure is caught and logged, never allowed to block the text
reply (`charts_for`'s `rescue`).

`AnalyticsAgent` is the first ReAct agent to declare an `output_schema`
(`message` + optional `chart_hint`) in production. Its `chart_hint` is read
directly off the analytics chat's own persisted final message via
`Container[:projection]` — not relayed through the root's free-text answer,
which would be an unreliable channel for structured data. See
`docs/superpowers/specs/2026-07-11-react-analytics-agent-charts-design.md`
for the full design rationale.

## The `run_at` fence

Solves duplicate job deliveries, retries after deploys, double-clicked
resumes, and zombie jobs mid-LLM-call. Key:
`re_act:<tenant>:chat:<root_chat_id>:run_at` — root-scoped, so one fence
governs the whole tree (superseding the orchestrator stands down every
sub-agent loop, descents included). `RedisFenceSignal#acquire` is a CAS: it
writes its own `run_at` only if `>=` the cached value; a stale delivery
exits immediately, writing no state (`RunAgent#exit_superseded`). Every
loop iteration re-checks `signal.status` for the same reason. Pause/halt
intent lives alongside as a separate signal value — the fence handles
*takeover*, the signal handles *user intent*.

### CAS — how a race between two dispatches actually resolves

CAS = **compare-and-swap**: read the currently stored value and
conditionally write a new one, as a single atomic step. The "atomic" part
is the whole point — a naive Ruby `GET` then `SET` would let two competing
job deliveries both read the old value before either writes, and both
would conclude they'd won. `RedisFenceSignal::ACQUIRE_LUA`
(`redis_fence_signal.rb:25`) closes that gap by running the read and the
conditional write as one Lua script on the Redis server, which executes it
with no other client's command interleaved in between:

```lua
local current = redis.call('GET', KEYS[1])
if current and tonumber(current) > tonumber(ARGV[1]) then return 0 end
redis.call('SET', KEYS[1], ARGV[1])
return 1
```

"Mine wins" means: the cached `run_at` is not *newer* than the one I'm
presenting. Only `RedisFenceSignal#acquire` (`redis_fence_signal.rb:68`)
needs this — it's the one call site actually contending to *become* the
winner. Every other read of fence state, including `#status`
(`redis_fence_signal.rb:77`, a plain `MGET`), is a **peek**: no write, so no
race to resolve, safe to call as often as callers like. Four places read or
acquire the fence, outermost to innermost — all going through the same
`InterruptSignal` built once per call (`root_chat_id:` + `run_at:`):

1. **`ReAct.run`** (`re_act.rb:22`, `stale?`) — a peek at the very top of the
   facade. If already known-superseded, `run` returns the same envelope the
   real fence check below would have produced, before touching the DB at
   all.
2. **`RunAgent#run`** (`run_agent.rb:39`, `signal.acquire`) — the actual CAS.
   Whichever `run_at` calls this last with the newest value wins; a stale
   one gets `Failure[:interrupted, ...]`, short-circuiting the rest of
   `run` (`check_depth`, `route_decision`, `advance` never execute).
3. **`RunAgent#advance`'s loop** (`run_agent.rb:60`, `signal.status`) —
   re-peeked on *every* iteration, not just once at entry. Catches a newer
   dispatch taking over the fence mid-run (e.g. a zombie job stuck in an
   LLM call while a fresh dispatch supersedes it).
4. **`RubyLLMToolAdapter#execute`** (`ruby_llm_tool_adapter.rb:42`) — the
   tightest-grained peek, right before a tool actually executes. Refuses to
   run a tool if the fence flipped between the loop's last checkpoint and
   the model deciding to call it.
5. **`RubyLLMToolAdapter#run_validated`** (`ruby_llm_tool_adapter.rb:115`) —
   a peek *after* a **leaf** tool ran, closing the one gap none of the
   checks above can: a fresher dispatch taking the fence *while this tool
   is still executing*. The tool's own writes run inside `Chat.transaction`;
   if the peek immediately after finds the fence superseded, it raises
   `ActiveRecord::Rollback` and the tool's writes never commit — the run
   reports the same `"superseded — standing down"` marker halt as a
   pre-execution refusal, instead of leaving a completed write behind for a
   dispatch that already lost. **Delegation tool calls skip this wrap** —
   same reasoning that already exempts them from `step_timeout`: a child
   run's own leaf writes already get this exact protection independently,
   one level down, inside the child's own `RubyLLMToolAdapter` instances;
   wrapping the whole delegation in one outer transaction would just hold a
   single Postgres transaction open for that entire nested multi-turn run
   for no protection it doesn't already provide piecemeal.

## See also

- Full specification: [`docs/re_act/re_act_specification_v2.md`](../../../docs/re_act/re_act_specification_v2.md)
- Main-loop flowchart source: [`docs/re_act/re_act_main_loop.mermaid`](../../../docs/re_act/re_act_main_loop.mermaid)
- Confirmation cascade sequence source: [`docs/re_act/confirmation_cascade.mermaid`](../../../docs/re_act/confirmation_cascade.mermaid)
- Chat status state machine source: [`docs/re_act/chat_status_state_machine.mermaid`](../../../docs/re_act/chat_status_state_machine.mermaid)
- Example host job: [`docs/re_act/example_sidekiq_agent_job.rb`](../../../docs/re_act/example_sidekiq_agent_job.rb)
- Assistant-agent tree design: `docs/superpowers/specs/2026-07-06-re-act-assistant-agents-design.md`
- Analytics chart-output design: `docs/superpowers/specs/2026-07-11-react-analytics-agent-charts-design.md`
- Multi-task host scheduler design: `docs/superpowers/specs/2026-07-22-multi-task-host-scheduler-design.md`
