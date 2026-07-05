# ReAct v2 Module — Phase 4 Design (Delegation & Cascade)

**Date:** 2026-07-06
**Source spec:** `docs/re_act/re_act_specification_v2.md` (v2.2) — the authority for all semantics.
**Predecessors:** `2026-07-05-re-act-v2-implementation-design.md` (Phases 0–2, delivered),
`2026-07-05-re-act-v2-phase-3-design.md` (Phase 3, delivered — #177).
Where documents conflict, the spec wins on semantics; this document wins on packaging.

---

## 1. Context & Decisions

Phase 3 is green: the loop runs live against Mistral, the gate parks a run
`awaiting_confirmation`, and the envelope reports it. But nothing can *resume* a parked
run — `RunAgent#route_decision` raises `NotImplementedError` — and nothing can *delegate*:
there is no `AgentTool`, no `blocked` cascade in practice, no `AskUser`, no agents DSL,
no TTL sweeper. Phase 4 delivers all of it (spec §12): the multi-agent half of the design.

**Decisions made in this brainstorm:**

1. **Full Phase 4 in one plan, staged 4a→4d**, each stage gated on green tests (the
   Phase 3 3a/3b pattern).
2. **The class-name persistence convention stands.** `chats.agent` keeps storing an
   actual class name; `ReAct::Agents::Resolver` is unchanged. The new **Agent Registry**
   (DSL name → definition class) serves *composition only*: `sub_agent` reference
   resolution, slot-3 descriptions, and `ReAct.compose`. No migration this phase.
3. **`ReAct.compose` requires registration** — it defines and registers a *real named
   class*, never an ephemeral config. Rationale: resume recovers an agent's config via
   `chats.agent → constantize → .config`; an unregistered classless config would strand
   any composed tree the moment it suspends, and suspension is the point of Phase 4.
   This supersedes spec §4.5's "composed configs are ephemeral" for this codebase.

**Standing decisions carried forward:** owner is `Account`; shared `assistant_*` tables;
GoodJob/ActiveJob; tenant-scoped Redis fence keys; demo agents stay neutral in spec
support (no care_connect domain coupling).

## 2. Layout (additions this phase)

```
app/domains/re_act/
├── re_act.rb                          # + ReAct.compose
├── jobs/
│   └── confirmation_ttl_sweeper_job.rb
└── services/
    ├── agents/
    │   ├── base.rb                    # ReAct::Agents::Base — definitions DSL (§4.5)
    │   └── registry.rb                # ReAct::Agents::Registry — name → class
    ├── application/
    │   ├── run_agent.rb               # route_decision becomes real (§7.3)
    │   └── apply_decision.rb          # approve / deny / answer — marker-row stamping
    └── infrastructure/tools/
        ├── agent_tool.rb              # delegation (§7.2)
        └── ask_user_tool.rb           # elicitation (§9.3 mechanism)
```

Modified: `ruby_llm_tool_adapter.rb` (propagate branch, delegation timeout exemption),
`acts_as_chat_session.rb` (current-ToolCall capture), `domain/ports/tool_context.rb`
(optional `tool_call`), `envelope_builder.rb` + facade (pending-context enrichment),
`jobs/agent_run_job.rb` (fence cleanup), `config/initializers/good_job.rb` (sweeper
cron entry — this app configures GoodJob cron there, not in a recurring.yml),
`spec/support/re_act_demo.rb` (demo agents rewritten on the DSL, orchestrator added).

Dependency rule after this phase: unchanged — `domain/` stays pure (the `tool_call`
attribute on `ToolContext` is `Types::Any.optional`, an opaque reference like `chat`);
ActiveRecord/ruby_llm/Redis stay under `models/`, `jobs/`, `infrastructure/`.
`agents/` (DSL + registry) depends only on domain structs + `infrastructure/tools/agent_tool.rb`.

## 3. Stage 4a — Delegation & Cascade (up)

### 3.1 `ToolContext#tool_call` — how a tool learns its own ToolCall row

`find_or_spawn` keys children by `spawning_tool_call`. Per the Phase 0 spike (Q4), the
ToolCall row is persisted *before* the tool's `execute` runs and the LLM tool-call id is
observable via `chat.on_tool_call`. Therefore:

- `ActsAsChatSession#wire!` adds `@chat.on_tool_call { |tc| @current_tool_call_id = tc.id }`
  and passes a reader lambda to each adapter.
- `RubyLLMToolAdapter#tool_context` resolves the row —
  `ReAct::ToolCall.find_by(tool_call_id: current_id)` — and sets it on the context.
- `Domain::Ports::ToolContext` gains two loop-plumbing attributes:
  `attribute :tool_call, Types::Any.optional.default(nil)` (opaque reference, same
  treatment as `chat`/`user`) and `attribute :run_at, Types::Coercible::Float.optional.default(nil)`
  — the fence token a delegation must inherit. The adapter fills both (`run_at` from its
  signal); non-delegation tools simply ignore them.

### 3.2 `ReAct::Infrastructure::Tools::AgentTool`

A `Ports::Tool` (passes the shared `"a ReAct tool port"` example). Constructed from a
registry name + optional slot-3 `description:` override (spec §4.5/§7.2); never
hand-wired with a class.

- `name` = the agent's registry name (string). `description` = override or
  `Registry.description_for(name)`. `schema` = `{goal: {type: :string, required: true,
  description: "The complete goal for the sub-agent — it sees nothing else"}}`.
- `confirmable?` defaults false; a per-composition `confirmable: true` flag gates
  *entering* a sensitive agent (spec §7.2).
- `call(context:, goal:, decision: nil)` — `decision` is never LLM-authored (not in the
  schema, so the `ActionContract` path never sees it); only `route_decision` passes it
  when re-invoking the tool directly during a descent (§4.1):
  1. Resolve the definition class through the registry **at call time** (lazy — load
     order irrelevant, edits propagate).
  2. **Sequential-delegation invariant** (spec §7.1): raise
     `Errors::ConcurrentDelegation` if `context.chat` has another non-terminal child
     whose `spawning_tool_call` differs from `context.tool_call`.
  3. `find_or_spawn`: `Chat.find_by(spawning_tool_call: context.tool_call)` or
     `Chat.create!(parent: context.chat, spawning_tool_call: context.tool_call,
     account: context.chat.account, agent: <definition class name>, goal:,
     depth: context.chat.depth + 1, status: :pending)` + `with_model(config.model)`.
     Idempotent — a resume descent lands on the existing child.
  4. `Application::RunAgent.new.call(chat: child, run_at: context.run_at, decision:)`
     — the root-scoped fence covers the whole tree, so the child acquires with the same
     token. `run_at` rides the context (§3.1); `decision` only ever arrives from a
     descent re-invocation. Both are loop plumbing, not LLM-visible arguments.
  5. Map the result:

     | Child result | AgentTool returns | Becomes |
     |---|---|---|
     | `Success(Completed)` | `Success(marshalled envelope)` | success observation (§10.4: `message` text + `data` as JSON) |
     | `Success(Suspended => s)` | `Success(s)` | the **propagate signal** (§3.3) — never an observation |
     | `Failure[reason, msg]` | `Failure[:tool_error, "sub-agent failed (#{reason}): #{msg}"]` | error observation — parent replans |

  A child hard failure is feedback; a child suspension is an unfinished action. A depth
  overrun surfaces as the child's `Failure[:max_depth]` → error observation at the
  parent (spec's level-3 depth guard assert).

### 3.3 Propagate — one new adapter branch, reusing the marker mechanics

The spec's `Propagate[s]` is realized without a new control-flow primitive.
`RubyLLMToolAdapter#run_port` grows one pattern-match arm:

```ruby
in Success(Domain::RunOutcome::Suspended => outcome) then propagate_halt(outcome)
```

`propagate_halt`: flip the executing chat — `blocked!` when
`outcome.pending_chat_id != @chat.id` (a descendant is pending — delegation), or
`awaiting_input!` when the tool suspended the chat itself (AskUser, §4.3) — then
`marker_halt(...)`. The marker (`tool_success` nil) keeps the delegation `Action`
pending in the projection, exactly like the gate's park. `RunAgent`'s existing
checkpoint ⑤ (`blocked`) does the rest: each ancestor returns `Suspended`, its own
parent's `AgentTool` sees it, propagates again — the cascade reaches the root with
zero new loop code, and every frozen ancestor holds a pending `delegate` ToolCall
(the §7.3 symmetry).

One adapter adjustment rides along: **delegation is exempt from `step_timeout`.** A
child run legitimately outlasts one tool-call budget; the child carries its own
`max_steps`/breaker guards. Implemented as a port predicate (`Ports::Tool#delegation?`,
default false; `AgentTool` true) the adapter consults before wrapping in `Timeout`.
(Deviation — spec is silent.)

### 3.4 Envelope enrichment

`awaiting_confirmation` / `awaiting_input` envelopes gain the spec §10.1 fields:
`chain` (agent names along the tree path root→pending chat), `pending_tool`,
`pending_args` (from the pending chat's unresolved ToolCall — the unstamped marker's
`parent_tool_call`), and for `awaiting_input` `question` (+ model-proposed `options`
from the `ask_user` args, replacing the default empty options).

Packaging: the facade builds a *pending context* (analogous to `final_answer_for`) —
load the pending chat from `Suspended#pending_chat_id`, read its pending ToolCall —
and passes it to `EnvelopeBuilder#call` as a keyword. The builder stays free of
ActiveRecord; it formats what it is given.

### 3.5 Stage gate

Full ReAct suite green. New coverage: `AgentTool` port contract + spawn idempotence +
`ConcurrentDelegation` + marshalling matrix (offline, fake `RunAgent`); adapter
propagate branch (blocked vs awaiting_input flips, marker outcome `nil`); `ToolContext`
tool_call capture through a stubbed session; envelope enrichment table; two-level
offline cascade — child gate fires → parent `blocked` → root envelope carries
`chain`/`pending_tool`/`pending_args`.

## 4. Stage 4b — Descent, ApplyDecision & AskUser

### 4.1 `route_decision` — recursive replay, no bespoke descent machinery (§7.3)

`RunAgent#route_decision(chat, decision)` replaces the Phase 2 stub:

- **Chat is `awaiting_confirmation` or `awaiting_input`** → `ApplyDecision` applies the
  decision locally (§4.2), then control falls through to `advance` — the loop continues:
  unwind on approve, replan on deny.
- **Chat is `blocked`** → locate its pending delegation (the unstamped marker's
  ToolCall), re-execute the corresponding `AgentTool` with the **frozen goal**, threading
  `decision:` down. Inside, `RunAgent.call(chat: child, decision:)` recurses — each level
  descends exactly one step; `find_or_spawn` lands on the existing child. When the child
  completes, its marshalled envelope stamps this chat's marker row and `advance`
  continues this chat's loop; the stack unwinds level by level to the root.
- **Suspends again during descent** (a second question, a new gate): `route_decision`
  surfaces that `Suspended` outcome and `run` returns it without advancing.
- **Chat in any other status with a `decision`** → `Failure[:invalid_decision, …]` —
  a stale resume (e.g. after a TTL deny already unwound the tree) is refused with no
  writes, mirroring the `ensure_open` discipline.

The fresh `run_at` of the resume enqueue covers the whole descent (root-scoped fence);
a double-clicked approve loses the CAS and exits silently — already-built behavior.

### 4.2 `ReAct::Application::ApplyDecision`

One service, three verbs, all ending in a **marker-row stamp**: update the existing
unstamped `:tool` message (content + `tool_success`) — never a second row. A stamped
marker becomes the `Observation` on the next projection, resolving the pending `Action`
per the §4.3 invariant.

| Verb | Trigger | Effect |
|---|---|---|
| **approve** | `awaiting_confirmation` + exactly `"approve"` | Execute the persisted pending ToolCall with **frozen args**: resolve the port from `config.tools` by name, re-check `allowed?(context)` at execution time (spec v2.2 — a permission revoked while parked still blocks, stamping the not-authorized error observation instead), run under `step_timeout`, stamp result (`tool_success` true/false by port result). The model is never re-invoked between approval and execution. |
| **deny** | `awaiting_confirmation` + anything else (`"deny"`, free text, TTL expiry) | **Deny-by-default:** only the exact reserved value `"approve"` executes. Stamp `"User denied: <tool>(<args>)"` — free text is appended (`"User denied: … — <text>"`) so a "no, use the 2020 scope instead" reply steers the replan — with `tool_success: false` (spec assert 8). TTL expiry uses the distinguishable text `"approval expired after <TTL>"` (§8.4). |
| **answer** | `awaiting_input` + any text | Stamp the `ask_user` marker with the answer text, `tool_success: true`. |

*Deviation note (answer):* spec §7.4 says the answer "lands as a user message"; stamping
the pending tool result instead is protocol-correct for function calling (the pending
tool_call must be resolved before the transcript can continue) and semantically identical
— the model reads the user's words as the `ask_user` observation.

### 4.3 `ReAct::Infrastructure::Tools::AskUserTool`

Framework-provided `Ports::Tool` (§9.3 mechanism): name `ask_user`, never confirmable,
schema `{question: {type: :string, required: true}, options: {type: :array, description:
"at most 4 short mutually exclusive labels"}}`.

`call(context:, question:, options: [])` flips nothing itself — it returns
`Success(Domain::RunOutcome::Suspended.new(chat_id: context.chat.root.id,
reason: :awaiting_input, pending_chat_id: context.chat.id))`, and the 4a propagate
branch parks the chat (`awaiting_input!` + marker). From any depth it rides the
identical cascade (§7.4); the envelope's `question`/`options` are read from the pending
ToolCall's persisted arguments (§3.4).

### 4.4 Decision transport

Resume is the existing enqueue: `AgentRunJob.perform_later(account_id, chat_id: root.id,
run_at: Time.current.to_f, decision: "approve" | "deny" | <free-text answer>)`. The
decision is a plain string — `ApplyDecision` interprets it against the pending chat's
status: for `awaiting_confirmation`, exactly `"approve"` approves and anything else
denies (deny-by-default, §4.2); for `awaiting_input`, any text is the answer.

### 4.5 Stage gate

Full suite green. New coverage: `ApplyDecision` verb matrix (approve executes frozen
args + re-checks `allowed?`, deny stamps + replans, answer stamps, expiry text);
`route_decision` local/descend/suspend-again/invalid branches (fakes); offline
integration — the full spec assert-7/8 round trip at depth 2 with scripted sessions:
park → approve → frozen-args execution → unwind to `completed`; park → deny → deepest
chat replans → tree completes; ask → answer → continue.

## 5. Stage 4c — Agents DSL, Registry, compose

### 5.1 `ReAct::Agents::Base` — the definitions DSL (§4.5)

Class-level DSL producing exactly the convention `Agents::Resolver` already consumes
(`.config` → memoized `AgentConfig`):

```ruby
class ResearchOrchestratorAgent < ReAct::Agents::Base
  agent_name  "research_orchestrator"      # registers on declaration; duplicates raise
  description "Coordinates research and reporting"
  model       "mistral-small-latest"
  role        "You are…"
  elicitation ReAct::Elicitation::ZERO_BUDGET
  tool        ReActDemo::LookupTool.new
  sub_agent   :city_researcher, description: "Delegates one city lookup…"  # lazy ref
  policy      max_steps: 8, confirmation_mode: :confirmable_tools
  output_schema SomeSchema                 # passthrough to AgentConfig (§10.3)
end
```

- `sub_agent` stores `(name, description:, confirmable:)`; it materializes as an
  `AgentTool` when `.config` builds the tools array. Class resolution stays inside
  `AgentTool#call` (call-time lazy), so definition/load order is irrelevant and one
  agent serves under many orchestrators.
- Registration happens when `agent_name` is declared (not `inherited` — the name is the
  registry key and abstract intermediates without names stay unregistered). Duplicate
  names raise at load.
- §10.3 `output_schema` runtime wiring (`with_schema` on the final turn) is **not** in
  Phase 3's session and stays deferred to Phase 5; the DSL and `AgentConfig` carry the
  value through so declaring it is already possible.

### 5.2 `ReAct::Agents::Registry`

Name → definition class: `register(name, klass)`, `resolve(name)` (unknown raises),
`description_for(name)`, `names`, and `lint!` — boot/CI check that (a) every registered
config constructs (which already enforces the elicitation prompt), and (b) warns on
`sub_agent` definition-graph cycles (`max_depth` remains the runtime enforcement,
spec §4.5). Test-reset hook (`reset!`) for spec isolation. Distinct from the dry-container
(capabilities) and from `Agents::Resolver` (persistence recovery) — three small objects,
three reasons to change.

### 5.3 `ReAct.compose` — registration-backed (user decision #3)

```ruby
ReAct.compose(name: "quick_triage", model: "…", role: "…", elicitation: "…",
              tools: [], agents: %i[city_researcher], policy: {}, description: nil)
```

Builds `Class.new(ReAct::Agents::Base)`, applies the DSL, `const_set`s it as
`ReAct::Composed::QuickTriage` (camelized name) so `chats.agent` constantizes on any
future resume, and registers it (duplicate name raises — compose is define-once, not
per-request). Returns the class, usable directly with `ReAct.spawn`.

### 5.4 Stage gate

Full suite green; demo agents in `spec/support/re_act_demo.rb` rewritten on the DSL
(existing Phase 3 smoke cassettes must keep replaying — the generated config must be
behavior-identical for `DemoAgent`). New coverage: DSL → `AgentConfig` mapping,
duplicate-name raise, lazy `sub_agent` materialization, `lint!` (cycle warning,
config-construction failure), compose (const naming, registration, spawn round trip).

## 6. Stage 4d — Lifecycle Guards & Live Smoke

### 6.1 `ReAct::ConfirmationTtlSweeperJob`

GoodJob cron (entry in `config/initializers/good_job.rb`, hourly — matching the
existing cron jobs there). Iterates tenants
(`Organization.find_each { |org| org.switch { … } }` — the Apartment pattern the host's
other cron jobs use); within each: find chats `status IN (awaiting_confirmation,
awaiting_input)` whose `updated_at` age exceeds their config's
`policy.confirmation_ttl`, and enqueue a **normal resume** with the expiry decision —
`AgentRunJob.perform_later(account_id, chat_id: chat.root.id, run_at: Time.current.to_f,
decision: ReAct::EXPIRE_DECISION)`. The tree unwinds through the ordinary deny path
(§8.4); the terminal envelope's observation text notes the expiry. Halt-while-blocked
remains a row sweep (no in-flight job to signal) — already the `close!`/halt semantics.

### 6.2 Fence-key cleanup

`RedisFenceSignal.clear!(root_chat_id)` already exists; `AgentRunJob` calls it when the
returned envelope status is terminal (`completed`/`failed`/`halted`/`closed`), fulfilling
the note in the signal's own docs. `ReAct::BaseJob` extraction only if the sweeper turns
out to share real setup with `AgentRunJob` (YAGNI check at implementation).

### 6.3 Live smoke — spec asserts 7–8 as real integration specs

Extends the Phase 3 VCR pattern (`:mistral` tag, `mistral-small-latest`, re-recordable;
fall back to `mistral-large-latest` if small-model multi-agent tool-calling proves
unreliable). Orchestrator + leaf demo agents (DSL-defined, leaf holds the confirmable
`ArchiveTool`):

1. **Cascade + approve (assert 7):** orchestrator delegates → leaf hits the gate → root
   envelope `awaiting_confirmation` with `chain: [orchestrator, leaf]`, `pending_tool`,
   `pending_args`; parent row `blocked`, leaf `awaiting_confirmation`. Resume with
   `"approve"` → frozen args execute exactly once → tree unwinds → root `completed`.
2. **Deny replan (assert 8):** same park; resume with `"deny"` → leaf reads the denial,
   replans, finishes without the tool → tree `completed`; the denial observation is in
   the leaf transcript.

### 6.4 Phase 4 exit criterion

Full `bin/rake` green — the entire suite (Assistant untouched: no migrations this
phase), all prior ReAct specs unchanged, everything above, cassettes replayable offline.
`graphify update .` refreshed.

## 7. Deferred to Follow-Up Slices

| Item | Phase |
|---|---|
| §10.3 `output_schema` runtime wiring (`with_schema` final turn) | 5 |
| `BlockingGate` (CLI/console) | when a consumer exists |
| `pipeline_id` column + pipelines (§7.5), instrumentation, elicitation evals, README + host wiring | 5 |
| Mid-tree `awaiting_input` UX niceties, parallel fan-out, approval authority, breaker cooldown | spec §13 — unchanged |

Everything in spec §13 (deferred/rejected) stays deferred/rejected.
