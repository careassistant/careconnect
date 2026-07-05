# ReAct v2 Module — Phase 3 Design (ruby_llm Integration)

**Date:** 2026-07-05
**Source spec:** `docs/re_act/re_act_specification_v2.md` (v2.2) — the authority for all semantics.
**Predecessor:** `docs/superpowers/specs/2026-07-05-re-act-v2-implementation-design.md` (Phases 0–2, delivered).
Where documents conflict, the spec wins on semantics; this document wins on packaging.

---

## 1. Context & Decisions

Phases 0–2 are green: the pure domain core, the `RunAgent` loop, `EnvelopeBuilder`,
`Prompt`, and `AtomicSignal`, all verified against fakes. The container holds five
placeholder keys that raise "arrives in Phase 3": `registry`, `gate`, `session_factory`,
`signal_factory`, `projection`. Phase 3 replaces all five with real adapters and gives
the module persistence, a job, and a live smoke test.

**Decisions made in this brainstorm (supersede the Phase 0–2 doc's pre-recorded ones):**

1. **No new tables — shared persistence.** `ReAct::Chat`, `ReAct::Message`,
   `ReAct::ToolCall`, and `ReAct::AIModel` are ReAct's *own model classes* pointing at
   the **existing** `assistant_chats`, `assistant_messages`, `assistant_tool_calls`, and
   `assistant_ai_models` tables (`self.table_name` + the same `acts_as_*` FK overrides
   the Assistant models already use). The Phase 0–2 doc's `re_act_*` tables are dropped.
2. **One shared status vocabulary.** Assistant's integer `status` enum is extended with
   ReAct's states; both domains declare their enum from one frozen superset constant.
3. **No row discrimination.** ReAct rows and Assistant rows coexist in the shared
   tables; neither model scopes the other out. Both domains see all rows.
4. **`chats.agent` stores an actual class name** (Assistant precedent). Config
   resolution is automatic by agent name: constantize and ask the class for its config.
   No dedicated `agent_name` column.
5. **Minimal registry now.** `agent_config_for(chat)` ships as a small resolver over the
   class-name convention; the §4.5 definitions DSL (`ReAct::Agents::Base`,
   auto-registration, `lint!`) stays in Phase 4 and will build on the same convention.
6. **First tools are neutral demo tools** living in spec support — Phase 3 does not
   couple ReAct to care_connect domain logic.
7. **Smoke test is a VCR-tagged rspec integration spec** against `mistral-small-latest`
   (same pattern as existing LLM specs), not a throwaway runner script.
8. **Delivery is two-staged (approach B):** stage 3a lands shared persistence and must
   keep the entire existing Assistant suite green before stage 3b (runtime) starts.

**Standing decisions carried forward:** owner is `Account`; job backend is
GoodJob/ActiveJob; Redis backs the fence; `dry-validation` is added to the Gemfile in
this phase alongside its only consumer (`ActionContract`).

**Coupling note.** Sharing tables intentionally couples the two domains at the
persistence layer (the Phase 0–2 doc's "zero coupling" is superseded by user decision).
The ReAct `domain/` and `application/` layers remain pure — the coupling lives only in
`models/` and `infrastructure/`.

## 2. Layout (additions this phase)

```
app/domains/re_act/
├── re_act.rb                          # + facade: ReAct.run, ReAct.spawn
├── jobs/                              # autoload root → ReAct::*
│   └── agent_run_job.rb               # ReAct::AgentRunJob (GoodJob)
├── models/                            # autoload root → ReAct::*
│   ├── chat.rb                        # ReAct::Chat      → assistant_chats
│   ├── message.rb                     # ReAct::Message   → assistant_messages
│   ├── tool_call.rb                   # ReAct::ToolCall  → assistant_tool_calls
│   └── ai_model.rb                    # ReAct::AIModel   → assistant_ai_models
└── services/
    ├── container.rb                   # placeholders replaced with real registrations
    ├── application/contracts/
    │   └── action_contract.rb         # dry-validation of LLM-produced tool args
    ├── agents/
    │   └── resolver.rb                # ReAct::Agents::Resolver (the `registry` key)
    └── infrastructure/                # → ReAct::Infrastructure::*
        ├── llm/
        │   └── acts_as_chat_session.rb  # ReAct::Infrastructure::LLM::ActsAsChatSession
        ├── tools/
        │   └── ruby_llm_tool_adapter.rb # halt + checkpoint enforcement point
        ├── signals/
        │   └── redis_fence_signal.rb
        ├── gates/
        │   └── suspending_gate.rb
        └── persistence/
            └── trajectory_projection.rb
```

The `LLM` acronym is already declared in `config/initializers/inflections.rb`, so
`infrastructure/llm/` autoloads as `ReAct::Infrastructure::LLM::` with no new config.
Specs mirror the tree under `spec/domains/re_act/`.

**Dependency rule** (spec §3) after this phase: `domain/` unchanged (dry-struct/dry-types
only); `application/` gains `dry-validation` via `contracts/`; `ruby_llm`, Redis, and
ActiveRecord appear only under `models/`, `jobs/`, and `infrastructure/`.

## 3. Stage 3a — Shared Persistence

### 3.1 Migrations (additive, on the tenant-scoped `assistant_*` tables)

```ruby
add_reference :assistant_chats, :spawning_tool_call,
              foreign_key: { to_table: :assistant_tool_calls }, index: true, null: true
add_column    :assistant_chats, :depth, :integer, default: 0, null: false
add_column    :assistant_chats, :goal,  :text
add_column    :assistant_messages, :tool_success, :boolean
```

**Deviations from spec §5.1 — all forced by sharing the table, all enforced at the
ReAct model level instead:**

| Spec §5.1 item | Phase 3 resolution |
|---|---|
| `chats.user` reference, `null: false` | Existing nullable `account_id`; `ReAct::Chat` validates presence |
| Check constraint `parent_id IS NULL OR spawning_tool_call_id IS NOT NULL` | Impossible DB-wide — Assistant children have `parent_id` without a spawning tool call. `ReAct::Chat` validation |
| `agent_name :string` | Existing `agent` text column (stores a class name) |
| `status :string, default "pending"` | Existing integer `status`, extended enum (§3.2); DB default stays `0`; ReAct sets `:pending` explicitly at spawn |
| `parent` reference | Already exists |
| `pipeline_id :string` | Deferred to Phase 5 with its only consumer (§7.5 pipelines) |

### 3.2 Status enum — one shared superset

The canonical mapping moves to a frozen constant on the table's original owner,
`Assistant::Chat::STATUSES`; **both** models build their enum from it so neither can
ever read an unmapped integer:

```ruby
STATUSES = {
  open: 0, active: 1, closed: 2, error: 3,                      # existing (Assistant)
  pending: 4, running: 5, blocked: 6, awaiting_confirmation: 7, # ReAct (§5.2)
  awaiting_input: 8, paused: 9, completed: 10, failed: 11, halted: 12
}.freeze
```

- `Assistant::Chat` keeps `enum :status, STATUSES, prefix: true` — its `status_open?` /
  `status_closed!` API is byte-for-byte unchanged; the new states are inert there.
- `ReAct::Chat` declares `enum :status, Assistant::Chat::STATUSES` **unprefixed**, so
  `running!`, `paused!`, `halted!`, `completed!`, `closed?` match spec §5.2 and the
  already-written `RunAgent` call sites.
- ReAct **reuses `closed: 2`** — same archival semantics in both domains (Assistant's
  `close_children_chats` callback and ReAct's `close!` tree sweep agree in spirit).
  `error` stays Assistant-only; ReAct has its own `failed`.

### 3.3 Models

Each ReAct model sets `self.table_name` to the assistant table and wires `acts_as_*`
with ReAct class names, so ReAct associations return ReAct objects. None of Assistant's
callbacks, scopes, compaction, or context-window logic comes along — that is the point
of separate classes.

```ruby
module ReAct
  class Chat < ApplicationRecord
    self.table_name = "assistant_chats"
    acts_as_chat messages: :messages, message_class: "ReAct::Message",
      messages_foreign_key: :assistant_chat_id,
      model: :ai_model, model_class: "ReAct::AIModel",
      model_foreign_key: :assistant_ai_model_id

    enum :status, Assistant::Chat::STATUSES     # unprefixed (§3.2)

    belongs_to :account
    belongs_to :parent, class_name: "ReAct::Chat", optional: true
    belongs_to :spawning_tool_call, class_name: "ReAct::ToolCall", optional: true
    has_many   :sub_chats, class_name: "ReAct::Chat", foreign_key: :parent_id,
                           dependent: :destroy

    validates :account, presence: true
    validate  :non_root_requires_spawning_tool_call   # replaces the §5.1 check constraint

    RESUMABLE = %w[awaiting_confirmation awaiting_input paused blocked].freeze
    def resumable? = RESUMABLE.include?(status)
    def close!     # §5.2 — tree sweep, skips completed/failed
    def root       = parent ? parent.root : self
    def tree       = [self] + sub_chats.flat_map(&:tree)
    def tree_cost  # total tokens across the tree's messages
  end
end
```

**Deviation:** ruby_llm 1.14.1's AR integration has no `cost` API, so the spec's
`tree.sum { _1.cost.total }` is not implementable as written; `tree_cost` returns the
tree-wide token total (input + output) from the existing message token columns instead.
Money-cost rollup is deferred until the gem exposes pricing.

`ReAct::Message` / `ReAct::ToolCall` / `ReAct::AIModel` mirror the Assistant models'
`acts_as_message` / `acts_as_tool_call` / `acts_as_model` wiring with ReAct class names.
`dependent: :destroy` on `sub_chats` follows spec §5.2 (the retention question stays
open in §13 of the spec).

**Row coexistence:** per user decision there is no discrimination — Assistant queries
can see ReAct rows and vice versa. Mitigating facts: Assistant's sweeps/scopes filter on
Assistant-only statuses (`status_open`), and ReAct states never match them. One known
sharp edge: `Assistant::Chat#agent_instructions` constantizes `agent` and calls
`.instructions` — it would fail on a ReAct agent class; acceptable because nothing
routes ReAct chats into Assistant's orchestrator. Noted, not guarded.

### 3.4 TrajectoryProjection

`ReAct::Infrastructure::Persistence::TrajectoryProjection.from(chat)` — the real
implementation behind the `projection` container key. Mapping (spec §5.3) over
`chat.messages.order(:created_at)`:

| Message row | Steps produced |
|---|---|
| `assistant` with tool_calls | `Thought(text)` (only when content present — terse models skip the preamble) + one `Action(tool_name:, arguments:)` per tool_call |
| `tool` role, `tool_success` true/false | `Observation(content:, success: message.tool_success)` |
| `tool` role, `tool_success` **nil** | **skipped** — an unstamped tool message is not a real execution result. ruby_llm's halt always persists a tool message, so a gate suspension leaves a *marker* row (`tool_success` nil); skipping it keeps the gated `Action` pending per the §4.3 invariant ("resolved only by its execution result or its denial") |
| `assistant` without tool_calls, last message | `FinalAnswer(text)` |
| `assistant` without tool_calls, mid-transcript | `Thought(text)` |
| `system` / `user` (and Assistant's `app`/`summary`, defensively) | skipped |

The §4.3 invariants already validate at `Trajectory` construction (Phase 1), so the
projection *is* the corrupt-history detector spec §8.2 wants a resuming job to run
first. No extra code.

### 3.5 Stage gate

The **entire existing Assistant spec suite stays green** after the enum extraction and
migrations, before any 3b work starts. Plus: model specs (validations, `close!` sweep,
`tree`, enum round-trips through both models on the same row) and projection
row-fixture specs (each mapping shape, one invariant-violation raise).

## 4. Stage 3b — Runtime

### 4.1 `ReAct::Infrastructure::LLM::ActsAsChatSession`

The real `Ports::ChatSession` behind `session_factory`
(`.call(chat, config:, gate:, signal:)`):

- Construction wires the chat: system prompt via `Prompt.system_for(config, config.tools)`
  (once, on fresh chats), model from `config.model`, every `Ports::Tool` wrapped in the
  halt adapter (§4.2) via `with_tools`.
- `first_or_continue` → `chat.ask(chat.goal)` when the transcript has no user message
  yet, else `chat.complete` (the Phase 0 spike proved re-entry from the persisted
  transcript). `continue` → `chat.complete`.
- Both return `Success()` / `Failure[:llm_error, msg]`; RubyLLM transport/API errors are
  rescued at this boundary only.

### 4.2 `ReAct::Infrastructure::Tools::RubyLlmToolAdapter`

One heartbeat's enforcement point (spec §6.2). Wraps a `Ports::Tool` as a
`RubyLLM::Tool` (name/description/params derived from the port's `schema`; `context` is
a reserved param name and never declared). `execute` runs the fixed sequence; **every
branch returns `halt(...)`** so control always returns to `RunAgent`'s checkpoints:

1. Build `ToolContext(chat:, user: chat.account, agent_name: chat.agent, depth: chat.depth)`.
2. `tool.allowed?(context)` — false ⇒ error observation "not authorized for tool 'x'";
   never reaches the gate.
3. `gate.decision(action:, tool:, policy:)` — `:suspend` ⇒ `chat.awaiting_confirmation!`
   and halt; **nothing executes**. The pending ToolCall row is already persisted (spike
   Q4: it exists and is findable by `tool_call_id` before `execute` runs). ruby_llm
   persists the halt content as a `:tool` message regardless — that row stays a marker
   with `tool_success` nil, and the projection skips it (§3.4), so the gated Action
   remains pending.
4. Per-tool breaker — `breaker.open_for?(...)` ⇒ error observation "tool 'x' disabled
   after repeated failures — use another approach".
5. `ActionContract` validates the LLM-produced args — invalid ⇒ error observation with
   the validation messages.
6. `tool.call(context:, **args)` under `Timeout(policy.step_timeout)`:
   `Success(payload)` ⇒ observation content; `Failure[:tool_error, msg]` / timeout ⇒
   error observation.
7. Record the outcome so the persisted `:tool` message gets `tool_success` stamped. The
   exact hook (`on_end_message` callback vs post-execute lookup by `tool_call_id`) is a
   one-line placement decision made at implementation time; the spike already mapped the
   persistence timing, so this is not a design risk.

The deny/approve descent stays Phase 4 — Phase 3 proves suspension parks the run;
nothing resumes it yet.

### 4.3 `ReAct::Application::Contracts::ActionContract`

`dry-validation` contract (gem added now) checking required keys and primitive types
from the port schema. Invalid args are *feedback* (error observation), never exceptions
(spec §6.3).

### 4.4 `ReAct::Infrastructure::Signals::RedisFenceSignal`

The real `InterruptSignal` + fence behind `signal_factory`, per spec §8.2:

- Keys: `re_act:chat:#{root_chat_id}:run_at` (fence) and
  `re_act:chat:#{root_chat_id}:signal` (`"halt"|"pause"`) — root-scoped, one fence per tree.
  Deployed key shape is actually tenant-scoped (`re_act:#{tenant}:chat:...`), since this
  host's chat ids are per-tenant-schema (apartment) while Redis is a single global store.
- `acquire` — CAS via a Lua script: write my `run_at` only if `>=` cached; lose ⇒
  `Failure[:superseded, …]` (RunAgent already exits silently on it).
- `status` — one `MGET` of both keys per iteration: cached `run_at` > mine ⇒
  `:superseded`; else the signal key's value; else `:run`.
- Constructor requires `root_chat_id:` and `run_at:`. Writer API for host intent:
  `RedisFenceSignal.signal!(root_chat_id, :pause | :halt)`. Key cleanup on terminal
  states is the Phase 4 sweeper's job.
- Uses the app's existing Redis connection convention (located at implementation; the
  `redis` gem is already bundled).

### 4.5 `ReAct::Infrastructure::Gates::SuspendingGate`

The default `ConfirmationGate`, pure:

| `policy.confirmation_mode` | decision |
|---|---|
| `:never` | `:proceed` |
| `:confirmable_tools` (default) | `:suspend` iff `tool.confirmable?` |
| `:all_actions` | `:suspend` |

`BlockingGate` (CLI/console) is deferred — no consumer exists; the port seam is proven
by fakes.

### 4.6 `ReAct::Agents::Resolver`

The minimal registry behind the `registry` container key:
`agent_config_for(chat)` = `chat.agent.constantize.config`, where `.config` is a class
method returning a memoized `AgentConfig`. That convention is the whole Phase 3
contract; the Phase 4 DSL becomes a nicer way to author classes satisfying it. Unknown
or non-agent class names raise (`NameError`/`NoMethodError`) — a mis-tagged chat is a
bug, not feedback.

### 4.7 Job & facade

```ruby
module ReAct
  class AgentRunJob < ApplicationJob                 # follows Assistant::ChatAskJob
    queue_as :re_act
    retry_on RubyLLM::BadRequestError, wait: :polynomially_longer, attempts: 3

    def perform(account_id, chat_id:, run_at:, decision: nil)
      account              = Account.find(account_id)
      organization         = account.current_tenant
      Current.account      = account
      Current.organization = organization

      organization.switch do
        chat = Chat.find(chat_id)
        set_sentry_context(chat)                     # chat_id, account hashid, tenant
        envelope = ReAct.run(chat:, run_at:, decision:)
        Rails.logger.info(re_act: envelope.slice(:status, :chat_id))
      end
    end
  end
end
```

- Tenant handle is the positional `account_id` (ChatAskJob idiom), resolved through
  `account.current_tenant`; `Current` attributes set the same way.
- `run_at:` is required, stamped `Time.current.to_f` at **enqueue** time; `retry_on`
  re-executes with original args, so a retry keeps its token and a newer run supersedes
  it — exactly the fence contract (§8.1).
- The spec's `Notifier`/`Broadcast`/`Alerting` dispatch is host territory with no
  consumer yet — Phase 3 logs the envelope status and stops. Host wiring examples move
  to the Phase 5 README.
- No `ReAct::BaseJob` — one job doesn't justify a base class; extract when the Phase 4
  sweeper arrives.

**Facade** (on the `ReAct` namespace module):

- `ReAct.run(chat:, run_at:, decision: nil)` →
  `Application::RunAgent.new.call(...)` → `Application::EnvelopeBuilder` → the §10.1
  envelope hash. Synchronous.
- `ReAct.spawn(agent_class, goal:, account:)` → creates the root chat in the current
  tenant: `agent: agent_class.name, goal:, account:, depth: 0, status: :pending`, model
  resolved through `ReAct::AIModel` the same way Assistant chats resolve theirs. Returns
  the chat.
- `ReAct.compose` stays Phase 4 (it exists to build `AgentTool`s).

End-to-end enqueue:
`chat = ReAct.spawn(DemoAgent, goal: "…", account:)` →
`ReAct::AgentRunJob.perform_later(account.id, chat_id: chat.id, run_at: Time.current.to_f)`.

### 4.8 Container after Phase 3

All five placeholders replaced: `registry` → `Agents::Resolver.new`; `gate` →
`SuspendingGate.new`; `session_factory` / `signal_factory` → real factories;
`projection` → `TrajectoryProjection`. Every key remains overridable with `stub` in
specs; the Phase 2 suite keeps running unchanged against fakes.

## 5. Demo Tools, Testing & Smoke Test

**Demo tools** — spec support only (`spec/support/re_act/`), never in `app/`:

- `LookupTool` — read-only, canned structured data; unknown code ⇒
  `Failure[:tool_error, "no rows matched …"]` (feedback/breaker paths). Not confirmable.
- `ArchiveTool` — confirmable no-op write recording invocations on itself; proves the
  gate parks the run before any side effect.
- `DemoAgent` — satisfies the `.config` convention (Mistral model, both tools,
  `ZERO_BUDGET` elicitation, small `max_steps`); exercises the resolver end-to-end.

**Offline coverage (3b):**

| Unit | How |
|---|---|
| Demo tools + adapter-wrapped tools | existing `"a ReAct tool port"` shared example (LSP, spec §11.4) |
| `RubyLlmToolAdapter` | one spec per §6.2 branch: not-authorized, gate suspend, breaker open, invalid args, timeout, success/failure — stub tools, no LLM |
| `ActsAsChatSession` | fresh-vs-resume routing; `Failure[:llm_error]` on rescued transport errors (stubbed RubyLLM) |
| `ActionContract` | valid/invalid arg tables per schema shape |
| `RedisFenceSignal` | CAS win/lose/equal, signal precedence, status reads — real Redis, keys flushed per example |
| `SuspendingGate` | pure truth table (3 modes × `confirmable?`) |
| `Resolver` | resolves `DemoAgent`; unknown class raises |
| `AgentRunJob` | drives `perform` in the test tenant (GoodJob inline); asserts tenant switch + envelope logging |
| Container | all five keys resolve real adapters |

**Smoke test** — one VCR-tagged integration spec (`:mistral`, cassette against
`mistral-small-latest`, re-recordable via `RERECORD_CASSETTES=1`), two scenarios:

1. **Full completion:** `ReAct.spawn(DemoAgent, …)` → `ReAct.run` → model calls
   `LookupTool` ≥ once → `FinalAnswer` → envelope `:completed`; asserts persisted
   transcript rows, projected trajectory validity, `tool_success: true` stamped.
2. **Gate suspension:** goal steering the model to `ArchiveTool` → run parks
   `awaiting_confirmation`; envelope carries `chat_id`/`pending_chat_id` and the
   Approve/Deny options; the no-op never executed. (`pending_tool`/`pending_args`
   enrichment and resume/approve arrive with Phase 4's cascade.)

**Phase 3 exit criterion:** full `bin/rake` green — the existing Assistant suite, all
Phase 0–2 specs unchanged, and everything above.

## 6. Deferred to Follow-Up Slices

| Item | Phase |
|---|---|
| `AgentTool`, cascade/descent (`blocked`, `route_decision`), `AskUser`, TTL sweeper, fence-key cleanup | 4 |
| Agent definitions DSL (`ReAct::Agents::Base`), auto-registration, `lint!`, `ReAct.compose` | 4 |
| `BlockingGate` (CLI/console) | 4+ (when a consumer exists) |
| `ReAct::BaseJob` extraction | 4 (with the sweeper) |
| `pipeline_id` column + pipelines (§7.5), instrumentation, elicitation evals, README + host wiring examples | 5 |

Everything in spec §13 (deferred/rejected) stays deferred/rejected.
