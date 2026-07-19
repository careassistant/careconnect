# ReAct Core Engine — As-Built Specification

**Scope:** the framework itself — the Thought → Action → Observation loop, its
persistence model, the human-in-the-loop suspension/resume machinery, the
delegation mechanism, and the host integration surface. The concrete agents
registered on top of it (`agents/*.rb`), their domain tools
(`agents/tools/*`), the charts pipeline (`charts/`), and the host UI job
(`jobs/chat_job.rb`) are **out of scope** here.

**Status:** describes the implementation as of 2026-07-18. This supersedes
the design-time document `re_act_specification_v2.md` (Phase 1/2) wherever
the two disagree; § references in code comments still point at v2's section
numbering. Architecture overview with diagrams:
`app/domains/re_act/ARCHITECTURE.md`.

---

## 1. Design principles

1. **Dependency rule.** Arrows point inward. `domain/` is pure — no IO, no
   `ruby_llm`, no ActiveRecord; its only gem dependencies are
   `dry-struct`/`dry-types`. `application/` depends on domain ports.
   `ruby_llm`, Redis, and ActiveRecord appear only under `infrastructure/`.
2. **Write/read split.** `acts_as_chat` (ruby_llm's Rails integration) owns
   all writes during `ask`/`complete` — messages, tool calls, and tokens are
   persisted by the gem. `Domain::Trajectory` is a **projection** built from
   `chat.messages`; the loop's budget, breaker, and finish decisions read the
   projection and never write to it.
3. **Errors are feedback, not exceptions.** Every recoverable tool failure —
   invalid arguments, an authorization denial, a breaker trip, a timeout —
   becomes a failed Observation the model reads and replans around. Only
   hard aborts (LLM errors, budget exhaustion, circuit-open) end a run.
4. **Suspension is success.** A run that parks itself waiting for a human did
   exactly what it was told: `RunOutcome::Suspended` is a `Success` in the
   result ADT. Aborts are `Failure`.
5. **The loser writes nothing.** A dispatch that has lost the `run_at` fence
   exits without touching chat state, and (in `AgentRunJob`) without clearing
   the fence key the winner runs under.
6. **Frozen arguments.** Between a human's approval and the tool's execution
   the model is never re-invoked — approved arguments cannot drift.

---

## 2. Domain layer (`services/domain/`)

Pure value objects and one pure service. All structs are `Dry::Struct` over
`ReAct::Domain::Types` (`NonBlank` = non-empty strict string; `Depth` =
integer ≥ 0).

### 2.1 Steps (`steps/`)

| Step | Attributes | Meaning |
|---|---|---|
| `Thought` | `text` (NonBlank) | model reasoning text |
| `Action` | `tool_name` (NonBlank), `arguments` (Hash, default `{}`) | a tool invocation decision |
| `Observation` | `content` (coercible string), `success` (bool, default true) | a tool's response — success payload **or** recoverable error text |
| `FinalAnswer` | `text` (NonBlank), `data` (Hash, default `{}`) | terminal answer; `data` carries schema-declared output fields |

### 2.2 `Trajectory`

The read model every loop decision derives from. Attributes: `goal`
(NonBlank), `depth` (Depth), `steps` (array of the four step types via an
instance-based union — a plain struct union would coerce via `to_h` and
silently turn a `FinalAnswer` into a `Thought`).

Queries:

- `finished?` — the **last** step is a `FinalAnswer`.
- `action_count` — total `Action` steps (the `max_steps` input).
- `action_count_for(tool_name)` — actions for one named tool (the
  ask-budget input).
- `final_answer` — last `FinalAnswer`, searched from the end.
- `failure_streak` — trailing consecutive failed observations, scanning
  backwards, stopping at a `FinalAnswer` (the run-level breaker input).
- `failed_count_for(tool_name)` — failed observations attributed by
  adjacency to the named tool's most recent action (the per-tool breaker
  input).

Invariants (`violations` / `valid?`): `:observation_without_action` (an
observation not immediately preceded by an action, or as the first step),
`:steps_after_final_answer`, `:multiple_pending_actions` (more than one
action without a matching observation). Doubles as corrupt-history detection
after crashes or torn fence overlaps.

### 2.3 `Policy`

Loop guards, all with defaults:

| Attribute | Default | Enforced by |
|---|---|---|
| `max_steps` | 10 | `RunAgent#check_budget` (checkpoint ②) |
| `max_depth` | 2 | `RunAgent#check_depth` (pre-loop) |
| `ask_budget` | 2 | `RubyLLMToolAdapter#ask_budget_spent?` |
| `step_timeout` | 60 s | adapter + `ApplyDecision` (non-delegation tools only) |
| `max_consecutive_failures` | 3 | `FailureBreaker#check_run` (checkpoint ③) |
| `tool_failure_threshold` | 2 | `FailureBreaker#open_for?` (per-tool, in the adapter) |
| `confirmation_mode` | `:confirmable_tools` | `SuspendingGate` — enum `:never` / `:confirmable_tools` / `:all_actions` |
| `confirmation_ttl` | 86 400 s | `ConfirmationTtlSweeperJob` |

### 2.4 `AgentConfig`

The value object every run consumes: `name`, `description`, `model`
(all NonBlank), `provider` (optional symbol) + `assume_model_exists`
(default false) for models outside ruby_llm's registry, `role_prompt`,
`elicitation_prompt` (**required, no default** — never-ask must be an
explicit choice), `tools` (array), `policy` (Policy, defaulted), and
`output_schema` (optional).

### 2.5 `RunOutcome` and `AgentResult`

`RunOutcome` is the in-process result ADT:

- `Completed(chat_id)`
- `Suspended(chat_id, reason ∈ {:awaiting_confirmation, :awaiting_input, :paused}, pending_chat_id?)`

`chats.status` is the durable shadow of this ADT.

`AgentResult` is the envelope struct: `status` (enum: `completed`, `failed`,
`awaiting_confirmation`, `awaiting_input`, `paused`, `halted`, `closed`,
`running`), `message`, `options` (array of `Option(label, value)`), `data`
(hash). `#to_h` produces `{status:, message:, options:, **data}` and raises
`Errors::ReservedKeyCollision` if `data` claims a reserved key
(`status`/`message`/`options`).

### 2.6 `FailureBreaker`

Pure service; counts are **derived** from the trajectory (the messages table
is already the event log — a counter would drift on resume).

- `check_run(trajectory, policy)` → `Failure[:circuit_open, …]` when
  `failure_streak >= max_consecutive_failures`; the loop **aborts**.
- `open_for?(tool_name, trajectory, policy)` → true when
  `failed_count_for(tool) >= tool_failure_threshold`; the adapter returns an
  error observation ("tool disabled — use another approach") so the model
  **reroutes** — feedback, not abort.

### 2.7 Ports (`ports/`)

- **`Tool`** — the tool port. Contract: `Success(String|Hash)` →
  `Observation(success: true)`; `Failure[:tool_error, msg]` →
  `Observation(success: false)`. Flags (all default false):
  `confirmable?` (a human confirms each execution), `elicitation?` (the tool
  asks the human a question; ask-budget applies), `delegation?` (runs a whole
  sub-agent; exempt from `step_timeout` and the post-execution transaction
  wrap). `allowed?(context)` is authorization ("may this user EVER invoke
  this tool") — checked before the gate on every execution *and* re-checked
  on approve. `preflight(string_keyed_args)` is read-only pre-park
  validation for confirmable tools (default `nil` = runnable);
  `confirmation_message(args)` renders the "please confirm" text (generic
  default; overridable). `"context"` is a reserved parameter name — a schema
  claiming it fails `Registry.lint!`.
- **`ChatSession`** — the LLM boundary: `first_or_continue` (ask the goal on
  a fresh chat, else continue) and `continue` (one heartbeat).
- **`ConfirmationGate`** — `decision(action:, tool:, policy:)` →
  `:proceed | :suspend`, pure.
- **`InterruptSignal`** — `status` → `:run | :pause | :halt | :superseded`;
  `acquire` (fence CAS at job start) → `Success()` or
  `Failure[:interrupted, msg]`; `run_at` (the fencing token, inherited by
  delegations).
- **`ToolContext`** — injected by the adapter on every `allowed?`/`call`:
  `chat`, `user` (opaque host records), `agent_name`, `depth`, `tool_call`
  (the executing `ReAct::ToolCall` row), `run_at`.

`Errors` defines: `MaxStepsExceeded`, `MaxDepthExceeded`, `LlmUnavailable`,
`ConcurrentDelegation`, `ReservedKeyCollision`,
`MissingElicitationContract`.

---

## 3. The main loop (`Application::RunAgent`)

The single entry point for root runs, resumes, and delegation re-entries
alike. Dependencies arrive via `ReAct::Import` (dry-auto_inject over
`ReAct::Container`): `registry`, `breaker`, `gate`, `session_factory`,
`signal_factory`, `projection`, `decision_applier`.

`call(chat:, run_at:, decision: nil, on_turn: NOOP)` wraps `#run` and, on
`Failure` with reason in `FAILURE_REASONS`
(`:llm_error, :max_steps, :max_depth, :circuit_open, :invalid_state`),
stamps `chat.failed!`.

### 3.1 Once-per-call setup (`#run`)

Ordered short-circuit gates:

1. Resolve `AgentConfig` via `registry.agent_config_for(chat)` and build the
   signal (`root_chat_id: chat.root.id`, `run_at:`).
2. **Closed check** — `chat.root.closed?` → `Failure[:closed, …]`, no writes.
3. **Fence CAS** — `signal.acquire`; a stale delivery loses and exits with
   `Failure[:interrupted, "superseded"]`.
4. **Depth check** — `chat.depth > policy.max_depth` →
   `Failure[:max_depth, …]`.
5. **Decision routing** (only when `decision` present) — see §3.4. A routed
   result of `Suspended` returns immediately (the tree parked again
   mid-descent); otherwise fall through to `#advance`.

### 3.2 The loop (`#advance`)

```
chat.running!
session = session_factory.(chat, config:, gate:, signal:)
session.first_or_continue          # ask(goal) on a fresh chat, else complete
emit(on_turn)

loop do
  trajectory = projection.from(chat)     # re-projected EVERY iteration

  ① signal.status:  :superseded → exit, NO state writes
                    :halt       → chat.halted!; Failure[:interrupted, "halted"]
                    :pause      → chat.paused!; Suspended(:paused)   [*]
                    :run        → continue

  finished? → chat.completed!; Success(Completed)

  ② action_count >= max_steps          → Failure[:max_steps]
  ③ failure_streak >= max_consecutive  → Failure[:circuit_open]
                                          (+ "re_act.breaker_trip" notification)

  ④⑤ chat.reload.status (set by adapters mid-heartbeat):
      awaiting_confirmation | awaiting_input → Suspended(pending: chat)
      blocked                                → Suspended(pending: descendant)

  session.continue                      # the heartbeat: one more turn
  emit(on_turn)
end
```

`[*]` pause first re-checks for `blocked` — a pause that raced a descendant
suspension reports the descendant.

**Why a loop at all**, when `acts_as_chat`'s `ask` auto-continues until the
model stops: `RunAgent` needs a checkpoint **between every tool call**. It
gets one because every `RubyLLMToolAdapter#execute` ends in ruby_llm's tool
`halt(...)`, which returns control to the caller of `complete` instead of
auto-feeding the tool result back to the model.

**Observation injection is implicit.** The gem persists the halt content as
a `role: "tool"` message; `ActsAsChatSession`'s `on_end_message` callback
stamps its `tool_success` column; the loop's next `projection.from(chat)`
maps it to an `Observation(success:)`; and the next `chat.complete` re-sends
full message history, so the model's next Thought is generated with the
Observation in context. `RunAgent` never edits message content.

**`blocked_outcome`** finds the pending descendant via
`chat.tree.find { status ∈ PENDING_STATUSES }` — a **tree-wide** search
(`PENDING_STATUSES = awaiting_confirmation, awaiting_input, paused`), so a
suspension at any depth surfaces identically at the root. A `blocked` chat
with no pending descendant is `Failure[:invalid_state, …]`.

**`emit`** hands `on_turn` the turn's cumulative projected steps after the
first ask and after every heartbeat; listener exceptions are reported
(`Rails.error.report`) and swallowed — a broken host listener never aborts a
run.

### 3.3 Failure vocabulary

| Failure reason | Source | Chat status after `call` |
|---|---|---|
| `:closed` | closed root | unchanged |
| `:interrupted` (`"superseded"`) | fence lost | unchanged (loser writes nothing) |
| `:interrupted` (`"halted"`) | halt signal | `halted` |
| `:max_depth` | depth check | `failed` |
| `:max_steps` | budget checkpoint | `failed` |
| `:circuit_open` | run breaker | `failed` |
| `:llm_error` | `ActsAsChatSession#guard` | `failed` |
| `:invalid_state` | blocked w/o pending descendant | `failed` |
| `:invalid_decision` | decision on a non-parked chat, or no pending delegation | unchanged |

### 3.4 Decision routing and descent

`route_decision` dispatches on the chat's own status:

- `awaiting_confirmation` / `awaiting_input` → `ApplyDecision` locally
  (§4).
- `blocked` → **descend one level**: find `chat.pending_tool_call`, require
  the matching config port to be a `delegation?` tool, re-check
  `allowed?` (an unauthorized descent stamps a failure observation instead),
  then replay the delegation — `port.call(context:, goal:, decision:)`.
  `AgentTool#find_or_spawn`'s idempotency (§6.3) lands the replay on the
  existing child, and the decision threads down recursively until it reaches
  the chat that is actually parked.
- anything else → `Failure[:invalid_decision, …]`.

A descent result of `Suspended` bubbles as-is (parked again); a completed
delegation is stamped onto the pending marker (`stamp_pending`) as the
parent's observation, and the parent's own loop then resumes via `#advance`.

---

## 4. Applying human decisions (`Application::ApplyDecision`)

Three verbs — approve / deny / answer — all ending in a **marker-row
stamp**: the existing unstamped `role: "tool"` message is updated in place
(`content` + `tool_success`), never duplicated. Once stamped it becomes the
Observation on the next projection, resolving the pending Action.

- Constants: `APPROVE = "approve"`, `EXPIRE = "__expired__"` (the sweeper's
  synthetic decision).
- `call(chat:, decision:, config:, run_at:)` requires `chat.pending_marker`;
  dispatches on status: `awaiting_input` → answer, `awaiting_confirmation` →
  confirm, else `Failure[:invalid_decision, …]`.
- **Answer:** the decision text is stamped as a *successful* observation.
  `EXPIRE` instead stamps "no user answer — question expired after ⟨TTL⟩ …"
  with `tool_success: false`, so the model never proceeds on a fabricated
  answer.
- **Approve** (`decision == "approve"`, exact match): re-resolve the port
  from config by the frozen `ToolCall`'s name (unknown tool → failed stamp),
  **re-check `allowed?`** (a permission revoked while parked still blocks),
  then execute the persisted `ToolCall` arguments — frozen; the model is
  never re-invoked between approval and execution. Success stamps the
  payload (String as-is, otherwise JSON); `Failure` stamps the message as a
  failed observation; a nested `Suspended` bubbles (a delegation that parked
  again). Non-delegation ports run under `Timeout.timeout(step_timeout)`;
  timeout stamps a failed observation.
- **Deny** (anything other than `"approve"`): stamps
  `User denied: tool(args)` — with the free-text decision appended when it
  isn't the literal `"deny"` — as a failed observation. `EXPIRE` stamps
  "approval expired after ⟨TTL⟩ — treat as denied…".
- `stamp_pending(chat, content:, success:)` is the public helper `RunAgent`'s
  descent uses to record a completed/failed delegation.

---

## 5. Envelope (`Application::EnvelopeBuilder`) and prompt assembly

### 5.1 EnvelopeBuilder

`call(result, chat_id:, final_answer: nil, pending: nil)` maps the loop's
Result to one `AgentResult`. The envelope always speaks **from the root's
perspective** — `blocked` is a chat status only, never an envelope status.

| Input | Envelope status | Notes |
|---|---|---|
| `Success(Completed)` | `completed` | message = projected final answer text; `**final_answer.data` merged into data |
| `Success(Suspended(:awaiting_confirmation))` | `awaiting_confirmation` | options = Approve/Deny; data gains `pending_chat_id`, `chain`, `pending_tool`, `pending_args`; message = the tool's `confirmation_message` or "⟨chain⟩ wants to run tool(args)" |
| `Success(Suspended(:awaiting_input))` | `awaiting_input` | options = model-proposed labels capped at `MAX_INPUT_OPTIONS` (4); data gains `chain`, `question`; message = the question |
| `Success(Suspended(:paused))` | `paused` | options = Resume/Cancel |
| `Failure[:closed, msg]` | `closed` | terminal |
| `Failure[:interrupted, "superseded"]` | `halted` + `reason: :superseded` | terminal |
| `Failure[:interrupted, msg]` | `halted` | terminal |
| `Failure[reason, msg]` | `failed` + `reason`, `details` | terminal |

The 4-option cap exists because ask_user's schema says "at most 4" but
nothing enforces it at execution time; truncated choices stay reachable via
free text, which every elicitation prompt allows.

### 5.2 Prompt (`Application::Prompt`)

`system_for(config)` assembles the system prompt from five fixed slots,
joined by blank lines — never one hand-written blob:

1. `ROLE` — `config.role_prompt`.
2. `REASONING` — framework constant (Thought/Action/Observation discipline;
   read failed observations as information).
3. `TOOLS` — generated `- name: description` list, or a "no tools" line.
4. `ELICITATION` — `config.elicitation_prompt` verbatim.
5. `OUTPUT` — framework constant; when `config.output_schema` is set, an
   extra note requires the final answer to conform to the schema including a
   `message` field.

### 5.3 ActionContract (`Application::Contracts::ActionContract`)

Per-tool dry-validation contract built from the schema convention
`{name => {type:, description:, required:}}`, types
`:string | :integer | :number | :boolean | :array | :string_or_hash` (the
last accepts a JSON-encoded string or raw object interchangeably — models
send both). An empty schema validates permissively (args passed through,
keys symbolized). Invalid args are `Failure[:tool_error, "invalid
arguments: …"]` — feedback, never exceptions.

---

## 6. Infrastructure

### 6.1 `LLM::ActsAsChatSession`

`Ports::ChatSession` over an `acts_as_chat` record. Construction (`wire!`):

- Re-sets `chat.assume_model_exists` from config every time (ruby_llm keeps
  it as a transient attr_accessor, never persisted — without this, an
  out-of-registry model raises `ModelNotFoundError` on every turn after the
  first).
- Injects the system prompt **once** (only when no `role: "system"` message
  exists) and the output schema when declared.
- Registers `on_tool_call` (captures the current LLM tool-call id for the
  adapters' `ToolContext`) and wraps every port in a `RubyLLMToolAdapter`
  (`with_tools replace: true`).
- Registers `on_end_message` → `stamp_tool_success`. Because ruby_llm
  **chains** `on_end_message` callbacks rather than replacing them, a chat
  object reused across multiple `ReAct.run` calls in one process would stack
  stale closures; an `@re_act_active_session` pointer makes every closure
  but the newest a no-op.

`first_or_continue`: `fresh?` (no `role: "user"` messages at all) →
`chat.ask(chat.goal)`; otherwise `chat.complete` (plain full-history
resend). Every other turn-adder (the facade's `persist_plain_message`, the
`AgentTool#reuse` path) persists its own user message *before* this runs, so
`fresh?` never needs to detect goal changes.

`guard` converts `RubyLLM::Error` → `Failure[:llm_error, message]` — here
and nowhere else.

**Outcome stamping protocol:** adapters report each execution's outcome
(`true` = success observation / `false` = error observation / `nil` =
marker, no real execution) into an in-order queue; `stamp_tool_success`
pops one per persisted `role: "tool"` row and writes its `tool_success`
column. `nil` leaves the column unstamped, which is precisely what makes the
row a *pending marker* (§8). An empty queue (the gem's unknown-tool error
path persisted a row the adapter never saw) stamps `false` — that IS a
failed observation.

### 6.2 `Tools::RubyLLMToolAdapter` — the per-tool-call enforcement point

Wraps a `Ports::Tool` as a `RubyLLM::Tool`; also derives the JSON params
schema (`additionalProperties: false`, `strict: true`) from the port
schema. **Every branch of `execute` ends in `halt(...)`** so control always
returns to `RunAgent`'s checkpoints. The ordered pipeline:

1. **Fence peek** — `signal.status == :superseded` → marker halt
   ("superseded — standing down"), nothing runs.
2. **Authorization** — `port.allowed?(tool_context)` false → failure halt.
3. **Ask budget** — elicitation tools only: `action_count_for(name) >
   policy.ask_budget` over the current turn's projection (the current ask is
   already persisted, hence strictly-greater) → failure halt with an
   explicit "proceed with a stated assumption" instruction. The elicitation
   prompt's budget line is thereby a mechanical guarantee.
4. **Preflight** — confirmable tools only: `port.preflight(string_args)`
   non-nil → failure halt. A human is never asked to approve arguments
   already known to fail; the model self-corrects in the same turn.
   Deliberately *live* state (e.g. a provider busy right now) is not
   preflighted — it can change between park and approve, and `#call`
   re-validates on approve.
5. **Gate** — build a domain `Action`, ask `gate.decision(action:, tool:,
   policy:)` (instrumented as `re_act.gate`). `:suspend` →
   `chat.awaiting_confirmation!` + marker halt. **Nothing executes**; the
   decision (assistant message + `ToolCall` row) is already persisted and
   auditable.
6. **Per-tool breaker** — `breaker.open_for?` → failure halt ("disabled
   after repeated failures — use another approach"), instrumented as
   `re_act.breaker_trip` (scope `:tool`).
7. **Execute** (`run_validated`):
   - Args pass code normalization (`#`-prefix stripped from `*_code`/
     `*_codes` params — role prompts teach codes as `#C…` display strings)
     and the `ActionContract`; contract failure → failure halt.
   - **Non-delegation tools** run inside `Chat.transaction` under
     `Timeout.timeout(step_timeout)`, instrumented as `re_act.tool_call`.
     Immediately after the port returns, the fence is peeked **again**: if
     superseded mid-execution, `ActiveRecord::Rollback` discards the tool's
     own writes and a marker halt reports stand-down — a losing dispatch
     leaves no committed write behind.
   - **Delegation tools** skip both the timeout and the transaction wrap: a
     child run legitimately spans its own multi-turn loop and every leaf
     write inside it gets the same protection one level down.
   - Result finalization: `Success(Suspended)` → propagate (below);
     `Success(payload)` → success halt (String as-is, else JSON);
     `Failure` → failure halt; `Timeout::Error` → failure halt.
8. **Suspension propagation** (`propagate_halt`): a suspension is an
   unfinished action, not feedback. If `pending_chat_id` is this chat (its
   own `ask_user`) → `chat.awaiting_input!`; otherwise (a descendant parked)
   → `chat.blocked!`. Both end in a marker halt, leaving the Action pending
   via the unstamped tool row.

### 6.3 `Tools::AgentTool` — delegation

A whole sub-agent behind the tool port (`delegation? == true`). Schema: one
required `goal` string ("the complete, self-contained goal — the sub-agent
sees nothing else"). `decision` is **not** in the schema — never
LLM-authored; only `RunAgent`'s descent passes it. Construction takes an
`agent_ref` (registry name, resolved lazily at call time) and optional
description override / `confirmable:` flag. The runner is resolved fresh per
call (never memoized) so container stubs in specs aren't baked in.

`call(context:, goal:, decision: nil)`:

1. Resolve the definition; `find_or_spawn` the child (below); instrument
   `re_act.delegate`.
2. Run it: `runner.call(chat: child, run_at: context.run_at, decision:)` —
   the child inherits the root-scoped fence token.
3. `Completed` → flip the child to **`active`** (reusable, not terminal) and
   return `Success(marshal(child))` — the child's projected final answer
   text (+ `\n` + JSON data when an output schema populated it) becomes the
   parent's observation. `Suspended` → passed through **unwrapped** (the
   cascade). `Failure` → `Failure[:tool_error, "sub-agent failed (reason):
   …"]` — a child's hard failure IS feedback.

`find_or_spawn(context, goal, definition)` in priority order:

1. **Idempotency:** an existing chat with `spawning_tool_call_id ==
   context.tool_call.id` is returned as-is — a resume descent must land on
   the same child, never a duplicate.
2. **Sequential-delegation invariant:** any sub-chat in an in-flight status
   (`pending running blocked awaiting_confirmation awaiting_input paused`)
   raises `Errors::ConcurrentDelegation` — at most one child in flight keeps
   pendings singular and the descent single-path.
3. **Reuse:** the specialist's most recent `:active` child is reused when
   the *delegating* chat's own last two untagged user turns show no topic
   shift (`Assistant::DiscourseContinuity.topic_shift?` — embedding
   bi-encoder, no LLM call; fewer than two turns defaults to continuation).
   `reuse` updates `goal` + `spawning_tool_call` and persists the new goal
   as a plain user message — history, and the specialist's memory of it, is
   left intact.
4. **Spawn:** otherwise close the stale `:active` child (if any) and create
   a fresh one: `parent`, `spawning_tool_call`, parent's `account`, agent
   name, `goal`, `depth: parent.depth + 1`, `status: :pending`, model wired
   from the definition's config.

### 6.4 `Tools::AskUserTool` — elicitation

The framework tool behind `awaiting_input` (`elicitation? == true`,
name `"ask_user"`). Schema: required `question` string, optional `options`
array ("at most 4" — enforced only at envelope render time). `#call` simply
returns `Success(Suspended(chat_id: root.id, reason: :awaiting_input,
pending_chat_id: own chat))` — the Suspended outcome IS the payload. The
adapter's propagation parks the chat; the question/options live in the
persisted `ToolCall` args, where the envelope reads them. Any agent holding
this tool can suspend a whole tree exactly the way a nested gate does.

### 6.5 `Gates::SuspendingGate`

The default `ConfirmationGate` — pure decision, no side effects:
`confirmation_mode :never` → `:proceed`; `:all_actions` → `:suspend`; else
(`:confirmable_tools`) → `tool.confirmable? ? :suspend : :proceed`.

### 6.6 `Signals::RedisFenceSignal`

The `run_at` supersession fence + pause/halt intent. Two tenant-scoped keys
per **root** chat (`re_act:<tenant>:chat:<root_id>:run_at` / `:signal`) —
Redis is global but `assistant_chats` is per-tenant-schema, so bare ids
would collide across organizations. One fence governs the whole tree.

- `acquire` — the only CAS: a Lua script reads the cached `run_at` and
  writes mine only if not older, atomically (two concurrent plain GET/SET
  starts would both think they'd won). Loss →
  `Failure[:interrupted, "superseded"]`.
- `status` — a read-only MGET peek of both keys: cached `run_at` newer →
  `:superseded`; else intent `"halt"`/`"pause"` → `:halt`/`:pause`; else
  `:run`. Safe to call arbitrarily often.
- Class helpers: `signal!(root_id, intent)` (host writes pause/halt),
  `clear!(root_id)` (both keys — called by `AgentRunJob` on terminal,
  non-superseded envelopes).

**The five fence checkpoints,** outermost to innermost — all through the
same `InterruptSignal` (`root_chat_id` + `run_at`):

1. `ReAct.run`'s `stale?` peek — exits before touching the DB at all.
2. `RunAgent#run`'s `acquire` — the actual CAS.
3. `RunAgent#advance`'s per-iteration `status` peek — catches takeover
   mid-run (e.g. a zombie job stuck in an LLM call).
4. `RubyLLMToolAdapter#execute`'s entry peek — refuses to run a tool if the
   fence flipped since the last loop checkpoint.
5. `RubyLLMToolAdapter#run_validated`'s post-execution peek inside the
   transaction — rolls back a leaf tool's writes if the fence was taken
   *while it executed*.

`Application::Signals::AtomicSignal` is the in-memory adapter of the same
port for tests/CLI: a shared `Fence` object (propose = CAS) plus
`pause!`/`halt!`/`run!` intent setters.

### 6.7 `Persistence::TrajectoryProjection`

`from(chat)` → `Domain::Trajectory`. Message rows → domain steps:

- **Turn scoping:** only messages with `id >=` the chat's last **untagged**
  `role: "user"` message (0 when none). A reused specialist chat or a
  multi-turn root would otherwise accumulate `action_count`/`failure_streak`
  across every turn ever asked and exhaust `max_steps` on turn 2+. A
  single-turn chat is unaffected.
- **Skipped:** roles `system user app summary`, plus any message whose
  `kind` is in `Message::TAGGED_KINDS` (`confirmation`, `decision`) — those
  are host-transcript annotations; an unskipped tagged row would also steal
  the `last:` slot used for FinalAnswer detection.
- **Assistant rows:** with tool calls → optional `Thought` (non-empty
  content) + one `Action` per tool call; the **last** relevant message with
  content (or `content_raw`) → `FinalAnswer` — from `content_raw` (schema
  output), `text` is the `"message"` field (fallback: the whole JSON) and
  `data` the rest; otherwise plain content → `Thought`.
- **Tool rows:** stamped (`tool_success` non-nil) →
  `Observation(content, success)`. **Unstamped rows are skipped** — an
  unstamped tool row is the gate's suspension marker or a torn write, not a
  real execution result, so the Action stays pending.

---

## 7. Persistence model (`models/`)

All four models sit over the shared `assistant_*` tables (the Assistant
domain's rows coexist; validations here must keep both valid).

### 7.1 `ReAct::Chat` (`assistant_chats`)

`acts_as_chat` with `ReAct::Message` / `ReAct::AIModel`. Unprefixed status
enum (shared `Assistant::Chat::STATUSES`) so `running!` / `completed!` /
etc. read naturally.

- Associations: `account` (required), `parent` (self-ref), `spawning_tool_call`
  (the parent's `ToolCall` that created this chat — **required on non-root
  chats**, model validation), `sub_chats` (dependent destroy).
- `goal` presence is validated.
- Status sets: `RESUMABLE = awaiting_confirmation awaiting_input paused
  blocked`; `TERMINAL_ON_CLOSE = completed failed`; `IN_FLIGHT = pending
  running blocked awaiting_confirmation awaiting_input paused`.
- `root` (walk up), `tree` (self + recursive sub_chats), `resumable?`.
- `pending_marker` — the latest **unstamped** `role: "tool"` row
  (`tool_success IS NULL`): the pending action awaiting a human (gate
  suspension, ask_user question, or in-flight delegation).
  `pending_tool_call` — its parent `ToolCall`.
- `close!` — terminal archival: every non-terminal chat in the tree →
  `closed`, in one transaction. A closed root refuses all future runs.
- `engaged` scope — not closed/error/failed (the facade's `find_chat`
  filter).
- `order_messages_for_llm` override — rejects `TAGGED_KINDS` rows so
  confirmation prompts and human decisions render in the host transcript but
  never reach the model.
- `tree_cost` — token total across the tree (ruby_llm 1.14.1 exposes no
  money cost).

**Status state machine (engine-relevant transitions):**

```
pending → running                       (job start)
running → completed | failed | halted | paused
        | awaiting_confirmation         (gate)
        | awaiting_input                (ask_user)
        | blocked                       (a descendant suspended)
awaiting_confirmation → running         (approve/deny resume)
awaiting_input        → running         (answer resume)
paused / blocked      → running         (resume / descent pass-through)
completed → active                      (AgentTool: delegated child only)
active    → running                     (reuse) | closed (topic shift)
any non-terminal → closed               (close!)
```

`active` is delegation-only: `RunAgent` never sets it and root chats never
enter it.

### 7.2 `ReAct::Message` (`assistant_messages`)

`acts_as_message` wiring; none of `Assistant::Message`'s
broadcast/compaction behavior. `TAGGED_KINDS = confirmation decision` —
host-transcript-only annotations. `parent_tool_call` maps the non-standard
FK (`assistant_tool_call_id`). Scopes: `by(role)`, `untagged`
(`kind IS NULL`), `without_tool_calls`. Before-create hooks copy the chat's
`account_id` and current `status` onto the row.

### 7.3 `ReAct::ToolCall` / `ReAct::AIModel`

Minimal `acts_as_tool_call` / model wiring over `assistant_tool_calls` /
the shared AI-model table.

---

## 8. Suspension, cascade, and resume

**Gate park (own chat):** adapter pipeline step 5 — chat →
`awaiting_confirmation`, marker halt, ToolCall args frozen and persisted,
nothing executed. Loop checkpoint ④ returns `Suspended`.

**Elicitation park (own chat):** `ask_user` returns `Suspended`; adapter
propagation → `awaiting_input`, marker halt. Same checkpoint.

**Cascade (ancestors):** `AgentTool` passes a child's `Suspended` through
unwrapped; each ancestor's adapter propagation flips that ancestor to
`blocked` with its own marker. Every ancestor's loop then returns
`Suspended` via `blocked_outcome`'s tree-wide pending search. The job dies;
the whole tree is parked in Postgres. (A child's *failure*, by contrast,
becomes an Observation — the parent replans.)

**Resume:** a fresh `AgentRunJob`/`ReAct.run` with the decision as
`message`. The facade routes it as a decision because `chat.root.resumable?`;
`RunAgent#route_decision` descends `blocked` chats level by level (idempotent
child lookup by `spawning_tool_call_id`) until it reaches the parked chat,
where `ApplyDecision` stamps the marker; each ancestor's loop resumes and
reads the stamped observation on its next projection.

**Deny-by-timeout:** `ConfirmationTtlSweeperJob` (cron, per tenant) finds
chats parked in `awaiting_confirmation`/`awaiting_input` whose `updated_at`
is older than their policy's `confirmation_ttl` and enqueues a **normal
resume** with the `__expired__` decision — the tree unwinds through the
ordinary deny/answer path with expiry-noting observation text.

---

## 9. The facade (`ReAct`)

The host integrates at the job boundary and this envelope contract.

### 9.1 `ReAct.run(chat:, run_at:, message: nil, &on_turn)`

Callers have exactly one thing to say: `message`.

1. **Stale peek** — if the signal already reads `:superseded`, return the
   superseded envelope without touching the DB.
2. **Message routing** — if the root is `resumable?`, `message` is the
   `decision` (approve/deny/answer/resume text); otherwise it's an ordinary
   next turn, persisted as a plain untagged `role: "user"` message *before*
   the run.
3. Run `Application::RunAgent` (with `on_turn` when given).
4. **Decision recording** — a real, *applied* decision (not `__expired__`,
   not a `Failure` result) is persisted as a `role: "user"` message tagged
   `kind: "decision"`, timestamped at receipt (before the run — so it sorts
   ahead of the steps it authorized).
5. **Envelope** — built with the projected final answer (completed runs) and
   the pending context (suspended runs): the pending chat's `chain` (config
   names root → pending), `pending_tool`, `pending_args`, and
   `pending_message` — the confirmable tool's own `confirmation_message`,
   because the tool that resolved the args is best placed to phrase the
   prompt.
6. **Suspension recording** — for `awaiting_confirmation`/`awaiting_input`
   envelopes, the prompt text is persisted as a `role: "assistant"` message
   tagged `kind: "confirmation"` (renders in the transcript; invisible to
   the model and projection).
7. Returns `envelope.to_h`.

### 9.2 `ReAct.spawn(agent_class, goal:, account:)`

Creates a persisted pending **root** chat (`depth: 0`) for the agent class,
wiring the model (`provider:` / `assume_exists:`) from config, in a
transaction.

### 9.3 `ReAct.find_chat(agent_class, account:)`

The latest `engaged` root chat for the class+account, or nil. Read-only —
staleness/rollover policy stays with the host; pair with `spawn` (and
`Chat#close!`) when nothing usable comes back. Also exposed as sugar:
`MyAgent.find_chat(account:)`.

### 9.4 `ReAct.compose(name:, model:, role:, elicitation:, …)`

Ad-hoc agent composition: creates a real constant under `ReAct::Composed`
(named **before** registration, so `chats.agent` can constantize on resume),
then drives the same `Agents::Base` DSL. Duplicate names (registry or
constant) raise `Registry::DuplicateName`.

---

## 10. Agent definition framework (`services/agents/`)

*(The framework, not the concrete agents.)*

### 10.1 `Agents::Base` — definition DSL

One class per agent; class-level DSL: `agent_name` (declaring it **is**
registering the class), `description`, `model` (+ `provider:`,
`assume_model_exists:`), `role`, `elicitation`, `output_schema`,
`tool(port)`, `sub_agent(name, description:, confirmable:)` (a lazy
registry reference wrapped in an `AgentTool` — load order irrelevant),
`policy(**options)`. `.config` memoizes the assembled
`Domain::AgentConfig` — construction is also where the required
elicitation prompt is enforced.

### 10.2 `Agents::Registry`

DSL name → definition class catalog. `register` raises `DuplicateName` on a
name claimed by a *different* class; `resolve` raises `KeyError` for unknown
names. Serves composition (sub_agent resolution, tool-slot descriptions,
`ReAct.compose`).

`lint!` — the boot/CI contract check:

1. Constructs every registered config (enforces required attributes).
2. Rejects any tool schema claiming the reserved `context` param.
3. Enforces the elicitation-prompt contract: markers for the
   ask-vs-assume boundary (`/assum/`), ask-before-act framing (`/\bask\b/`),
   a stated budget (`/budget/`); prompts that aren't zero-budget
   (`/budget:?\s*0\b|never ask/`) must also mention options. Missing markers
   raise `Errors::MissingElicitationContract`.
4. Warns (never raises) on sub-agent definition cycles and on references to
   unregistered agents — `Policy#max_depth` remains the runtime enforcement.

`ReAct::Elicitation::ZERO_BUDGET` is the framework's canonical never-ask
prompt constant.

### 10.3 `Agents::Resolver`

Persistence recovery: `chats.agent` stores an actual class name;
`agent_config_for(chat)` = `chat.agent.constantize.config`. Failures raise —
a mis-tagged chat is a bug, not model feedback. Registered in the container
as `:registry` (the key `RunAgent` injects).

---

## 11. Jobs (engine-owned)

### 11.1 `AgentRunJob`

The unit of execution — queue `re_act`; `retry_on RubyLLM::BadRequestError`
(polynomial backoff, 3 attempts). `perform(account_id, chat_id:, run_at:,
message: nil)`: account-first tenant resolution (`Current` attributes +
`organization.switch`), Sentry context, then `ReAct.run` instrumented as
`re_act.run`. **`run_at` is required and stamped `Time.current.to_f` at
enqueue time** — retries re-execute with the original args, so a retry keeps
its fencing token and a newer dispatch supersedes it. After the run:
`Broadcaster.push` flushes the per-turn UI buffer, and the fence keys are
cleared **only** on terminal envelope statuses
(`completed failed halted closed`) that are **not** `reason: :superseded` —
the loser never clears the key the successor runs under.

### 11.2 `ConfirmationTtlSweeperJob`

Cron (queue `cron`), iterates every organization's tenant; see §8
deny-by-timeout. Per-organization errors are logged and skipped.

---

## 12. Wiring and observability

**Container** (`ReAct::Container`, dry-container): `breaker`, `registry`
(= `Agents::Resolver`), `gate` (= `SuspendingGate`), `session_factory`
(= `ActsAsChatSession.factory`), `signal_factory`
(= `RedisFenceSignal.method(:new)`), `projection`
(= `TrajectoryProjection`), `decision_applier` (= `ApplyDecision`). Blocks
resolve per-request (no memoization); every key is overridable via
constructor injection (`ReAct::Import` / `RunAgent` kwargs) — how specs
substitute doubles.

**`ActiveSupport::Notifications` events:**

| Event | Emitted by | Payload |
|---|---|---|
| `re_act.run` | `AgentRunJob` | `chat_id`, `agent_name`, `run_at`, `message`, `status` |
| `re_act.gate` | adapter | `chat_id`, `tool_name`, `decision` |
| `re_act.tool_call` | adapter | `chat_id`, `tool_name`, `success` |
| `re_act.breaker_trip` | adapter (`scope: :tool`) / `RunAgent` (`scope: :run`) | `chat_id`, `scope`, `tool_name?` |
| `re_act.delegate` | `AgentTool` | `parent_chat_id`, `child_chat_id`, `agent_name` |

**`ReAct::Broadcaster`** (`ActiveSupport::CurrentAttributes`) is the
per-turn UI buffer: tools accumulate touched records; the host flushes with
`push` (which drains, so each turn emits only its own deltas).

---

## 13. Envelope contract summary

Every run — root or delegated — yields one hash:
`{status:, message:, options:, **data}`.

| status | resumable? | typical `data` |
|---|---|---|
| `completed` | no (terminal) | `chat_id`, schema-declared output fields |
| `failed` | no (terminal) | `reason` (`:llm_error` / `:circuit_open` / `:max_steps` / `:max_depth` / `:invalid_state`), `details` |
| `awaiting_confirmation` | yes | `chat_id`, `pending_chat_id`, `chain`, `pending_tool`, `pending_args` |
| `awaiting_input` | yes | `chat_id`, `pending_chat_id`, `chain`, `question` |
| `paused` | yes | `chat_id` |
| `halted` | no (terminal) | `chat_id`; `reason: :superseded` when fenced out |
| `closed` | no (terminal) | `chat_id` |

`blocked` never appears as an envelope status — the envelope always speaks
from the root's perspective, reporting the pending descendant's status.
