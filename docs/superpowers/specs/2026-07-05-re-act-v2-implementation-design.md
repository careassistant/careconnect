# ReAct v2 Module — Implementation Design (Phases 0–2)

**Date:** 2026-07-05
**Source spec:** `docs/re_act/re_act_specification_v2.md` (v2.2) — the authority for all semantics.
This document maps that spec onto this codebase and scopes the first delivery slice.
Where the two conflict, the spec wins on semantics; this document wins on packaging.

---

## 1. Context & Decisions

- **Standalone module.** `ReAct` lives at `app/domains/re_act/` with zero coupling to the
  existing `Assistant` domain. The hand-rolled `Assistant::ReactAgent` is v1 design history
  and is neither reused nor modified.
- **Scope: Phases 0–2 only** (spec §12): minimal spike, pure domain core, and the `RunAgent`
  loop green against a fake `ChatSession`. No migrations, no ActiveRecord models, no real
  LLM adapter, no job in this slice.
- **Decisions pre-recorded for Phase 3** (not implemented here):
  - Persistence tables are **tenant-scoped** (Apartment): `re_act_chats`,
    `re_act_messages`, `re_act_tool_calls`.
  - The spec's `chats.user` owner is **`Account`** (public-schema model, like
    `assistant_chats.account_id`).
  - Job backend is **GoodJob/ActiveJob** (keyword args), not the spec example's Sidekiq.
    Redis (already in the stack) backs the `run_at` fence.
- **Gems:** add `dry-auto_inject` (pairs with existing `dry-container`; needed for the
  spec-canonical `include Import[...]` in `RunAgent`). `dry-validation` is deferred to
  Phase 3 alongside its only consumer (`ActionContract` → tool adapter). `dry-struct`,
  `dry-types` (transitive), `dry-monads`, `dry-container`, `redis`, `ruby_llm` 1.14.1,
  `ruby_llm-schema` are already present.
- **Verified up front:** ruby_llm 1.14.1 supports the halt mechanism the design depends
  on — `RubyLLM::Tool#halt` exists and `Chat#complete` short-circuits auto-continuation
  when a tool returns `Tool::Halt` (gem source `lib/ruby_llm/chat.rb:247–251`). The spike
  proves it at runtime.

## 2. Layout

The app's domain convention (`config/application.rb`): each subdirectory of
`app/domains/<domain>/` is an autoload root for the namespace.

```
app/domains/re_act/
├── re_act.rb                          # namespace module (exists; facade methods arrive Phase 3+)
└── services/                          # autoload root → ReAct::*
    ├── container.rb                   # ReAct::Container (dry-container) + ReAct::Import (dry-auto_inject)
    ├── elicitation.rb                 # ReAct::Elicitation::ZERO_BUDGET constant
    ├── domain/                        # → ReAct::Domain::* — pure; deps: dry-struct/dry-types only
    │   ├── types.rb                   # NonBlank, Depth (§4.1)
    │   ├── steps/                     # → ReAct::Domain::Steps::{Thought,Action,Observation,FinalAnswer} (§4.2)
    │   ├── trajectory.rb              # read model + §4.3 invariants
    │   ├── policy.rb                  # §4.4
    │   ├── agent_config.rb            # §4.5 — raises on blank elicitation_prompt
    │   ├── run_outcome.rb             # Completed | Suspended (§4.6)
    │   ├── agent_result.rb            # envelope + RESERVED_KEYS raise (§10.1–10.2)
    │   ├── failure_breaker.rb         # pure, trajectory-derived (§4.8)
    │   ├── errors.rb                  # §4.9
    │   └── ports/                     # → ReAct::Domain::Ports::*
    │       ├── tool.rb                # + ToolContext (§4.7)
    │       ├── chat_session.rb
    │       ├── confirmation_gate.rb
    │       └── interrupt_signal.rb
    └── application/                   # → ReAct::Application::*
        ├── run_agent.rb               # §6.1 canonical loop
        ├── envelope_builder.rb        # Result → AgentResult (§10)
        ├── prompt.rb                  # 5-slot system prompt assembly (§9.1)
        └── signals/atomic_signal.rb   # in-memory InterruptSignal (tests/CLI)
```

Phase 3 later adds `models/chat.rb` (→ `ReAct::Chat`), `jobs/agent_run_job.rb`, and
`services/infrastructure/*` (adapters, registry, `RedisFenceSignal`, gates,
`TrajectoryProjection`). Phase 4 adds `services/agents/*` and `AgentTool`.

**Dependency rule** (spec §3): `domain/` imports nothing but dry-struct/dry-types;
`application/` depends on domain + ports; nothing in this slice references `ruby_llm`,
Redis, or ActiveRecord. Specs mirror the tree under `spec/domains/re_act/`.

**Naming deviation from spec:** step classes are `ReAct::Domain::Steps::Thought` etc.
(Zeitwerk maps `domain/steps/thought.rb` to the `Steps` namespace) rather than the spec's
bare `ReAct::Domain::Thought`. All other constant names follow the spec.

## 3. Phase 0 — Minimal Spike

Throwaway script at `docs/re_act/spike/phase0_spike.rb`, run manually via
`with-rvm rails runner`. Not production code; archived or deleted once Phase 3 confirms
its findings. **Provider: Mistral — `mistral-small-latest` first; fall back to
`mistral-large-latest` only if small proves lacking (e.g. unreliable tool-calling).**

Setup: inline ActiveRecord models on scratch `spike_*` tables on the **dev Postgres**
database (sqlite3 is not in the bundle) with `acts_as_chat` / `acts_as_message` /
`acts_as_tool_call` — the app's real Postgres schema is untouched; tables are dropped in
an `ensure` block after the run.

| # | Assert | Answers |
|---|---|---|
| 1 | A tool returning `halt(...)` inside `chat.ask` stops auto-continuation after exactly one tool execution; assistant message + tool call + tool result rows persisted | The design's riskiest assumption (spec §12) |
| 2 | `chat.complete` on the same chat re-enters from the persisted transcript | The loop heartbeat (`ChatSession#continue`) |
| 3 | An assistant message without tool calls is detectable as the terminal turn | `FinalAnswer` classification for the future projection |
| 4 | *(question, not assert)* How an executing tool obtains its own ToolCall row id | Required for `spawning_tool_call` in Phase 4; answer written into this doc's follow-up notes |

Exit criterion: asserts 1–3 PASS with a live Mistral call, plus a documented answer to
question 4. If assert 1 fails, the spec's pinned fallback applies — manual message
management behind the `ChatSession` port; no port or envelope changes — and this document
gets amended before Phase 2 starts.

Asserts 4–8 of the spec's spike (cross-process resume, child chats, fence, cascade,
descent) move to the Phase 3–4 effort where their machinery exists.

## 4. Phase 1 — Domain Core

Spec §4 implemented as written, every object a `Dry::Struct` value object or pure service
(no IO, no mutable state):

- `Types` — `NonBlank`, `Depth`.
- `Steps` — `Thought`, `Action(tool_name:, arguments:)`, `Observation(content:, success:)`,
  `FinalAnswer`. Frozen defaults; symbols per project convention where hashes have defaults.
- `Trajectory` — `finished?`, `action_count`, `final_answer`, `failure_streak`,
  `failed_count_for(tool_name)`; the three §4.3 invariants validated at construction
  (Observation only after Action; nothing follows FinalAnswer; at most one pending Action).
- `Policy` — §4.4 defaults, frozen.
- `AgentConfig` — raises on blank `elicitation_prompt`; `ReAct::Elicitation::ZERO_BUDGET`
  provided as the leaf default text.
- `RunOutcome::Completed | Suspended(reason:, pending_chat_id:)`.
- `AgentResult` — envelope; `to_h` raises `Errors::ReservedKeyCollision` on
  `status`/`message`/`options` collisions in `data`.
- `FailureBreaker` — `check_run(trajectory, policy)` → `Success()/Failure[:circuit_open]`;
  `open_for?(tool_name, trajectory, policy)`.
- `Ports` — `Tool` (5 methods incl. `confirmable?`, `allowed?(context)`), `ToolContext`,
  `ChatSession` (2 methods), `ConfirmationGate` (1), `InterruptSignal` (1).
- `Errors` — `MaxStepsExceeded`, `MaxDepthExceeded`, `LlmUnavailable`,
  `ConcurrentDelegation`, `ReservedKeyCollision`.

**Specs:** one file per object. Property-style specs for trajectory invariants and
`failure_streak`; breaker as a pure-function truth table; a shared example
`"a ReAct tool port"` (name/description/schema/confirmable?/allowed?/call contract)
created now so every Phase 3+ tool — including `AgentTool` — inherits the LSP contract
test (spec §11.1 L / §11.4).

## 5. Phase 2 — The Loop Against Fakes

- `RunAgent` — the §6.1 canonical listing: `ensure_open` → `acquire_fence` →
  `check_depth` → (`route_decision`) → `advance` with per-iteration checkpoints
  ① fence/intent, ② max_steps budget, ③ run-level breaker, ④/⑤ adapter-set suspension
  statuses. Dependencies via
  `include ReAct::Import["registry", "breaker", "gate", "session_factory", "signal_factory", "projection"]`.
- `EnvelopeBuilder` — maps `Success(Completed|Suspended) | Failure[reason, msg]` to the
  §10.1 envelope table, including `Failure[:closed]` → `{status: :closed}` and
  `reason: :superseded` under `halted`.
- `Prompt.system_for(config, tools)` — five fixed slots (§9.1): ROLE / REASONING /
  TOOLS / ELICITATION / OUTPUT. REASONING and OUTPUT have framework default text;
  ROLE and ELICITATION come from the config; TOOLS is generated from the tool list.
- `AtomicSignal` — in-memory `InterruptSignal` with settable `:run | :pause | :halt |
  :superseded`, plus a fence-CAS test double behavior (`acquire` succeeds/fails by token).
- `Container`/`Import` — dry-container registrations for `breaker`, `gate`,
  `session_factory`, `signal_factory`, `registry`, `projection`; every key overridable
  with `stub` in specs. `registry` and real factories get placeholder registrations that
  raise "wired in Phase 3" if resolved outside tests.

**Two deliberate adaptations (packaging only, no semantic change):**

1. **Projection is injected.** The spec homes `TrajectoryProjection` under
   `infrastructure/persistence/` (it reads `chat.messages`). `RunAgent` therefore takes
   `projection` from the container instead of referencing the class directly: Phase 2
   specs inject a scripted fake; Phase 3 registers the AR-backed real one. The loop never
   changes.
2. **`route_decision` is a stub.** The `decision:` parameter is in the signature (stable
   contract), but descent is §7.3/Phase 4 machinery. This slice raises
   `NotImplementedError` when `decision` is non-nil, pinned by a spec.

**Test rig (no ActiveRecord):**

- `FakeChat` — plain object with `status` + bang flips (`running!`, `completed!`,
  `halted!`, `paused!`), `reload` (no-op returning self), `root`, `closed?`, `depth`,
  `goal`.
- `FakeChatSession` — scripted per scenario: each `first_or_continue`/`continue` call
  mutates `FakeChat` state and advances a scripted trajectory sequence, or returns
  `Failure[:llm_error, …]`.
- Scripted projection fake returns the trajectory the scenario dictates.

**Exit criterion — the full §6.3 outcome matrix green:**

| Scenario | Expected |
|---|---|
| Model finishes | `Success(Completed)` → envelope `:completed` |
| Budget exhausted | `Failure[:max_steps]` → `:failed` |
| Trailing failure streak ≥ threshold | `Failure[:circuit_open]` → `:failed` |
| Chat flips `awaiting_confirmation` mid-heartbeat | `Success(Suspended(:awaiting_confirmation))` |
| Chat flips `awaiting_input` | `Success(Suspended(:awaiting_input))` |
| Chat flips `blocked` (descendant pending) | `Success(Suspended)` with descendant's reason + `pending_chat_id` |
| Signal `:pause` | chat `paused`, `Success(Suspended(:paused))` |
| Signal `:halt` | chat `halted`, `Failure[:interrupted]` |
| Signal `:superseded` | `Failure[:interrupted]`, **zero state writes asserted** |
| Root chat closed | `Failure[:closed]` → envelope `:closed`, no writes |
| Session returns `Failure[:llm_error]` | `Failure[:llm_error]` → `:failed` |
| Depth > `max_depth` | `Failure[:max_depth]` |
| Fence CAS loses | silent exit, no writes |
| `decision:` passed | `NotImplementedError` (this slice) |

Plus `EnvelopeBuilder` table-driven specs and `Prompt` slot-assembly specs
(all five slots present, elicitation text verbatim from config).

## 6. Deferred to Follow-Up Slices

| Item | Phase |
|---|---|
| `ruby_llm:install`-based migrations + tree columns (§5.1), tenant-scoped | 3 |
| `ReAct::Chat` model + status enum + `close!` (§5.2), owner = `Account` | 3 |
| `ActsAsChatSession`, halt adapter, tool registry, `RedisFenceSignal`, gates, real `TrajectoryProjection` | 3 |
| `ActionContract` (dry-validation) in the adapter | 3 |
| `AgentRunJob` (GoodJob), facade `ReAct.run/spawn/compose` | 3 |
| `AgentTool`, cascade/descent, `AskUser`, TTL sweeper, agent definitions DSL + registry | 4 |
| Pipelines, instrumentation, elicitation evals, README | 5 |

Everything in spec §13 (deferred/rejected) stays deferred/rejected.

## Spike Findings (Phase 0, run 2026-07-05)

- Assert 1 (halt stops auto-continuation): PASS with `mistral-small-latest` — exactly one
  tool execution; persisted roles `["user", "assistant", "tool"]`, no auto-continuation
  past the `Tool::Halt`.
- Assert 2 (chat.complete re-enters): PASS — `chat.complete` on the same record resumed
  from the persisted transcript and produced a final assistant message.
- Assert 3 (final-turn detection): PASS — the last message is `role == "assistant"` with
  zero associated tool_call rows, cleanly detectable as the terminal turn.
- Q4 (ToolCall row id): the LLM tool_call id (e.g. `"qAGOqeNv9"`) is exposed via
  `chat.on_tool_call { |tc| tc.id }` (works on the acts_as_chat model — it delegates to
  the underlying `RubyLLM::Chat`); the persisted row is recoverable via
  `ToolCall.find_by(tool_call_id: <llm id>)` — the spike observed
  `{"qAGOqeNv9" => 1}` mapping LLM id to row id. Phase 3's adapter should capture it there.
  Note: `on_tool_call` fires BEFORE the tool executes, and the gem persists the ToolCall
  row inside `persist_message_completion` (on_end_message) — which runs before tool
  execution too, so by the time a tool's `execute` runs, its row already exists and is
  findable by `tool_call_id`.
- Amendment: spike ran on scratch Postgres tables (sqlite3 not bundled), not SQLite as
  §3 of this doc originally said. `spike_*` tables were dropped in the script's `ensure`
  block; verified no `spike_*` tables remain in the dev database after the run.
