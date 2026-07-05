# ReAct Agent Module — Consolidated Specification v2.2

**Stack:** Ruby 3.3+, Rails 7+, `ruby_llm` (with `acts_as_chat` Rails integration), `dry-monads`, `dry-struct`, `dry-types`, `dry-validation`, `dry-container`, `dry-auto_inject`
**Style:** Domain-Driven Design, SOLID, railway-oriented programming via `Dry::Monads::Result`
**Namespace:** gem/domain `re_act`, Ruby module `ReAct` (Zeitwerk camelizes `re_act` → `ReAct` natively)
**Status:** Consolidates spec v1.0 and Addenda A–F. v2.1 added agent definitions, the Agent Registry, and composition (§4.5). v2.2 adds chat ownership (`user`), the `closed` status, chat-aware tools (`ToolContext`), and tool authorization (`allowed?`). The v1 file is retained as design history; where they conflict, this document wins.

---

## 1. Purpose & Scope

A self-contained module (`re_act`) implementing the ReAct pattern (Yao et al., 2022): a flat Thought → Action → Observation loop per agent, with composition hooks that make an agent registrable as a tool of another agent. Persistence is Rails-native via ruby_llm's `acts_as_chat`; execution is owned by host-app background jobs.

**In scope**

- The ReAct loop as an application service with full per-iteration control (we own the loop, not the gem).
- Tools behind a registry; sub-agents as child `Chat` records forming a delegation tree.
- Loop control: confirmation gate, human elicitation, failure breaker, interrupt/pause/halt, and a `run_at` supersession fence.
- Suspend/resume entirely from database state; confirmation and questions cascade from any depth to the root human.
- Monadic error handling end-to-end; a single structured result envelope for every run.
- Trajectory as an inspectable read model — the paper's interpretability claim, with `WHERE` clauses.

**Out of scope (v2)** — streaming, parallel/fan-out delegation, RL/fine-tuning, vector memory, group-chat topologies, UI (the host app owns rendering; this module owns the envelope contract).

---

## 2. Ubiquitous Language

| Term | Meaning |
|---|---|
| **Agent** | A configured runner (`AgentConfig`): model + tools + prompts + policy. Goal-agnostic. |
| **Agent Definition** | A class in `app/agents/` declaring an agent via the DSL; auto-registers on load. |
| **Agent Registry** | The named catalog of definitions; delegation and composition resolve agents by name. |
| **Chat** | The persisted aggregate (ruby_llm `acts_as_chat` row). One chat = one agent run. System of record. |
| **Trajectory** | Read-model projection of a chat's messages into domain Steps. |
| **Step** | `Thought` \| `Action` \| `Observation` \| `FinalAnswer`. |
| **Observation** | A tool's response — success payload *or* recoverable error text. The loop's feedback channel. |
| **Tool** | A port: name, description, schema, `confirmable?`, monadic `call`. Sub-agents satisfy it. |
| **Delegation** | An Action whose tool is another agent (`AgentTool` → child Chat). |
| **Envelope** | The structured result of any run: `{status, message, options, **data}`. |
| **Policy** | Loop guards: steps, depth, timeouts, breaker thresholds, confirmation mode, TTL. |
| **Fence** | The `run_at` supersession token — newest run wins, everyone else stands down. |
| **Gate** | The confirmation checkpoint before a confirmable tool executes. |
| **Cascade** | Suspension bubbling up the delegation tree to the root; resume descending back. |
| **Blocked** | Status of an ancestor frozen mid-delegation while a descendant awaits a human. |

One bounded context: `ReAct`. It knows nothing of the host app's domain; the host integrates at the job boundary (§8) and the envelope contract (§10).

---

## 3. Architecture Overview

```
lib/re_act/
├── domain/                          # Pure. No IO, no ruby_llm, no ActiveRecord.
│   ├── types.rb
│   ├── steps/                       # thought.rb, action.rb, observation.rb, final_answer.rb
│   ├── trajectory.rb                # read model + invariants
│   ├── policy.rb
│   ├── agent_config.rb              # requires elicitation_prompt (§9.3)
│   ├── run_outcome.rb               # Completed | Suspended
│   ├── agent_result.rb              # the envelope (§10)
│   ├── failure_breaker.rb           # pure — derives from trajectory
│   ├── ports/                       # tool.rb, chat_session.rb, confirmation_gate.rb, interrupt_signal.rb
│   └── errors.rb
├── application/
│   ├── run_agent.rb                 # THE loop (§6) — canonical listing
│   ├── envelope_builder.rb          # RunOutcome/Failure → AgentResult
│   ├── prompt.rb                    # slot assembly (§9.1)
│   └── contracts/action_contract.rb # dry-validation of tool args
├── infrastructure/
│   ├── llm/acts_as_chat_session.rb  # Ports::ChatSession over a Chat record
│   ├── tools/
│   │   ├── registry.rb              # dry-container
│   │   ├── ruby_llm_tool_adapter.rb # halt + checkpoint enforcement point
│   │   ├── agent_tool.rb            # delegation: find_or_spawn, cascade
│   │   └── ask_user_tool.rb         # elicitation → awaiting_input
│   ├── signals/redis_fence_signal.rb
│   ├── gates/                       # suspending_gate.rb (default), blocking_gate.rb (CLI)
│   └── persistence/trajectory_projection.rb
├── agents/
│   ├── base.rb                      # definition DSL + auto-registration (§4.5)
│   └── registry.rb                  # the Agent Registry: name → definition
├── container.rb                     # dry-container + dry-auto_inject wiring
└── re_act.rb                        # facade: ReAct.run(chat:, run_at:, decision:), ReAct.compose, ReAct.spawn
```

**Host-app convention:** agent definitions live in `app/agents/` (Zeitwerk-autoloaded), one class per agent — orchestrators and leaves alike:

```
app/agents/
├── account_review_agent.rb          # orchestrator: composes two sub-agents
├── usage_researcher_agent.rb        # leaf
└── account_messenger_agent.rb       # leaf
```

**Dependency rule:** arrows point inward. `ruby_llm`, Redis, and ActiveRecord appear only under `infrastructure/`. The domain's only gem deps are `dry-struct`/`dry-types` (value-object plumbing, not IO).

**Write/read split (CQRS-lite):** ActiveRecord + `acts_as_chat` own all writes during `ask`/`complete` — messages, tool calls, tokens are persisted by the gem automatically. The domain `Trajectory` is a projection built from `chat.messages`; all domain logic (breaker, budget, invariants, prompt context) consumes the projection and never writes.

---

## 4. Domain Model

### 4.1 Types

```ruby
module ReAct::Domain
  module Types
    include Dry.Types()
    NonBlank = Types::Strict::String.constrained(min_size: 1)
    Depth    = Types::Integer.constrained(gteq: 0)
  end
end
```

### 4.2 Steps (immutable `Dry::Struct` value objects)

```ruby
class Thought < Dry::Struct
  attribute :text, Types::NonBlank
end

class Action < Dry::Struct
  attribute :tool_name, Types::NonBlank
  attribute :arguments, Types::Hash.default({}.freeze)
end

class Observation < Dry::Struct
  attribute :content, Types::Coercible::String
  attribute :success, Types::Bool.default(true)    # false ⇒ recoverable error-as-feedback
end

class FinalAnswer < Dry::Struct
  attribute :text, Types::NonBlank
end
```

**Design rationale — observations are the feedback channel.** ReAct is a closed feedback loop: each Observation is appended to the transcript, the next Thought interprets it, the next Action is chosen in light of that interpretation (plain chain-of-thought is the open-loop version — a plan nothing can correct). This is why errors become observations instead of exceptions: `Observation(success: false)` injects feedback the model reads and replans around — retry/reroute logic we never write. Hard `Failure`s are reserved for what feedback cannot fix: the LLM unreachable, or the run-level breaker detecting the loop is reading feedback and still not converging. Corollary for tool authors: observations are raw feedback, thoughts are their interpretation — return informative, factual content ("no rows matched filter X", not "error"); the richer the signal, the better the next iteration steers.

### 4.3 Trajectory (read model)

```ruby
class Trajectory < Dry::Struct
  attribute :goal,  Types::NonBlank
  attribute :depth, Types::Depth
  attribute :steps, Types::Array.of(Thought | Action | Observation | FinalAnswer).default([].freeze)

  def finished?     = steps.last.is_a?(FinalAnswer)
  def action_count  = steps.count { _1.is_a?(Action) }
  def final_answer  = steps.reverse.find { _1.is_a?(FinalAnswer) }
  def failure_streak            # trailing consecutive failed observations
    steps.reverse.take_while { !_1.is_a?(FinalAnswer) }
         .select { _1.is_a?(Observation) }.take_while { !_1.success }.count
  end
  def failed_count_for(tool_name) = # per-tool failed observations (via paired Actions)
end
```

Constructed only by `TrajectoryProjection.from(chat)` (§5.3). Invariants — validated on projection, so they double as corrupt-history detection after crashes or torn fence overlaps:
- An `Observation` may only follow an `Action`.
- Nothing follows a `FinalAnswer`.
- A pending `Action` (no Observation yet) may only be resolved by its execution result or its denial.

### 4.4 Policy

```ruby
class Policy < Dry::Struct
  attribute :max_steps,                Types::Integer.default(10)
  attribute :max_depth,                Types::Integer.default(2)
  attribute :step_timeout,             Types::Integer.default(60)     # seconds per tool call
  attribute :max_consecutive_failures, Types::Integer.default(3)      # run-level breaker
  attribute :tool_failure_threshold,   Types::Integer.default(2)      # per-tool breaker
  attribute :confirmation_mode,        Types::Symbol.enum(:never, :confirmable_tools, :all_actions)
                                            .default(:confirmable_tools)
  attribute :confirmation_ttl,         Types::Integer.default(86_400) # deny-by-timeout (§8.4)
end
```

### 4.5 Agent Definitions, AgentConfig & the Agent Registry

**AgentConfig** remains the value object every run consumes:

```ruby
class AgentConfig < Dry::Struct
  attribute :name,               Types::NonBlank
  attribute :description,        Types::NonBlank   # slot-3 metadata when delegated to (§7.1)
  attribute :model,              Types::NonBlank
  attribute :role_prompt,        Types::NonBlank
  attribute :elicitation_prompt, Types::NonBlank                    # REQUIRED — no default (§9.3)
  attribute :tools,              Types::Array.of(Types::Any).default([].freeze)  # Ports::Tool instances
  attribute :policy,             Policy.default { Policy.new }
  attribute :output_schema,      Types::Any.optional.default(nil)   # RubyLLM::Schema class (§10.3)
end
```

Construction raises on a blank `elicitation_prompt` — elicitation behavior is deliberate per agent, never accidental (§9.3). `ReAct::Elicitation::ZERO_BUDGET` is the provided constant for leaves ("never ask; state assumptions in your final answer").

**Agent definitions** are how configs are authored: one class per agent in the host app's `app/agents/`, using the DSL from `ReAct::Agents::Base`. Defining a class *is* registering it (an `inherited`/load hook registers into the Agent Registry; duplicate names raise at boot):

```ruby
# app/agents/account_review_agent.rb
class AccountReviewAgent < ReAct::Agents::Base
  agent_name  "account_review"
  description "Reviews an account's health and follows up when warranted"
  model       "claude-sonnet-4-5"

  role        <<~ROLE
    You are an account review orchestrator. …
  ROLE

  elicitation <<~ELICIT
    ELICITATION POLICY …
  ELICIT

  tool      Tools::AskUser
  sub_agent :usage_researcher                       # registry reference — resolved lazily
  sub_agent :account_messenger,
            description: "Delegates drafting and sending ONE follow-up email. " \
                         "Provide recipient, findings summary, risk level."      # slot-3 override

  policy max_steps: 10, confirmation_mode: :confirmable_tools
  output_schema Schemas::Review
end
```

**The Agent Registry** (`ReAct.agents`) is the named catalog: a dry-container of `name → definition`, exposing `resolve(name)`, `description_for(name)`, `config_for(chat)` (keyed by the `chats.agent_name` column — how a resuming job or a descent re-entry recovers the right config), and `build_delegation_tool(name, description: nil)` → an `AgentTool` (§7.2). It is distinct from the tool registry: tools are capabilities; agents are compositions of capabilities.

**Composition rules — the point of the registry:**

- **`sub_agent :name` is a reference, not an embed.** Resolution happens lazily at spawn time, so definition/load order is irrelevant, one registered agent can serve under many orchestrators (leaf in one tree, mid-tier in another), and editing an agent's definition updates every composition that references it.
- **Ad-hoc composition** builds an orchestrator on demand from registered parts — "compose a ReAct agent depending on the need":

  ```ruby
  triage = ReAct.compose(
    name: "quick_triage", model: "claude-sonnet-4-5",
    role: "Run a fast risk check and summarize.", elicitation: ReAct::Elicitation::ZERO_BUDGET,
    agents: %i[usage_researcher],          # registry names → AgentTools
    policy: { max_steps: 6 }
  )
  chat = ReAct.spawn(triage, goal: "Quick risk check on acme-corp")
  ```

  Composed configs are ephemeral (not registered) unless explicitly registered; their sub-agent references still resolve through the registry.
- **Awareness doctrine enforced structurally (§7.1):** what a parent knows about a child is exactly `agent_name` + `description` — the registry hands out nothing else. The per-composition `description:` override tunes the slot-3 phrasing without touching the child.
- **Cycles:** lazy references make mutual composition structurally possible; `Policy#max_depth` remains the runtime enforcement, and `ReAct.agents.lint!` (boot/CI) warns on definition-graph cycles and validates every registered elicitation prompt (§11.4).

### 4.6 RunOutcome (in-process result ADT)

```ruby
module RunOutcome
  class Completed < Dry::Struct
    attribute :chat_id, Types::Integer
  end
  class Suspended < Dry::Struct                      # resumable — the tree is parked in Postgres
    attribute :chat_id,         Types::Integer      # ROOT chat — the only resume handle
    attribute :reason,          Types::Symbol.enum(:awaiting_confirmation, :awaiting_input, :paused)
    attribute :pending_chat_id, Types::Integer.optional.default(nil)  # who owns the pending action
  end
end

# Contract: Success(Completed | Suspended) | Failure[:max_steps|:max_depth|:llm_error|:circuit_open|:interrupted, msg]
```

Suspensions are `Success` — the run did exactly what it was told. Aborts are `Failure` — it did not reach the goal. This keeps the caller's pattern match honest. `chats.status` (§5.2) is the durable shadow of this ADT.

### 4.7 Ports

```ruby
module Ports
  class Tool
    def name         = raise NotImplementedError
    def description  = raise NotImplementedError
    def schema       = raise NotImplementedError          # JSON-schema-ish hash; "context" is a reserved
                                                          # param name — never declare it in a schema
    def confirmable? = false                              # true ⇒ human confirms each execution (§9.2)
    def allowed?(context) = true                          # false ⇒ user is not authorized — never executes (§9.2)
    # Success(String|Hash) → Observation(success: true)
    # Failure[:tool_error, msg] → Observation(success: false)
    def call(context:, **args) = raise NotImplementedError
  end

  # Injected by the adapter on every allowed?/call — how tools reach the user (§9.2).
  # chat/user are host records (AR); the domain treats them as opaque references.
  class ToolContext < Dry::Struct
    attribute :chat,       Types::Any                     # the executing chat (leaf of the tree)
    attribute :user,       Types::Any                     # chat.user — the run's owner
    attribute :agent_name, Types::NonBlank
    attribute :depth,      Types::Depth
  end

  class ChatSession                                       # the LLM boundary, per persisted chat
    def first_or_continue = raise NotImplementedError     # ask(goal) on fresh chat, else complete
    def continue          = raise NotImplementedError     # the loop heartbeat: chat.complete
  end

  class ConfirmationGate
    def decision(action:, tool:, policy:) = raise NotImplementedError   # :proceed | :suspend — pure
  end

  class InterruptSignal
    def status = :run    # :run | :pause | :halt | :superseded
  end
end
```

### 4.8 FailureBreaker (pure domain service — no mutable state)

Failure counts are *derived from the trajectory*; the chat's messages are already the event log, so a counter would be duplicate state that drifts on resume.

```ruby
class FailureBreaker
  def check_run(trajectory, policy)   # run-level: the loop is thrashing → abort
    return Failure[:circuit_open, "#{trajectory.failure_streak} consecutive failures"] \
      if trajectory.failure_streak >= policy.max_consecutive_failures
    Success()
  end

  def open_for?(tool_name, trajectory, policy)   # per-tool: disable → model reroutes (feedback)
    trajectory.failed_count_for(tool_name) >= policy.tool_failure_threshold
  end
end
```

Per-tool trip ⇒ recoverable observation ("tool 'x' disabled after repeated failures — use another approach"); run-level trip ⇒ `Failure[:circuit_open]`. Two tiers, same feedback philosophy as §4.2. (Half-open/cooldown across runs would need repository-backed state — deferred, §13.)

### 4.9 Errors

```ruby
module Errors
  MaxStepsExceeded      = Class.new(StandardError)
  MaxDepthExceeded      = Class.new(StandardError)
  LlmUnavailable        = Class.new(StandardError)
  ConcurrentDelegation  = Class.new(StandardError)   # sequential-delegation invariant (§7.1)
  ReservedKeyCollision  = Class.new(StandardError)   # envelope data keys (§10.2)
end
```

---

## 5. Persistence — `acts_as_chat` as System of Record

Adopt ruby_llm's Rails integration (`acts_as_chat` / `acts_as_message` / `acts_as_tool_call` / `acts_as_model`). Free: automatic message/tool-call persistence on every `ask`/`complete` (including failure cleanup), per-message token and per-chat cost tracking, the model registry, and broadcast hooks. The decisive win: **durable state makes suspend/resume a status flip, not a serialization project.**

### 5.1 Schema (on top of the `ruby_llm:install` generator)

```ruby
add_reference :chats, :user,   foreign_key: true, index: true, null: false     # the run's owner (v2.2)
add_reference :chats, :parent, foreign_key: { to_table: :chats }, index: true, null: true
add_reference :chats, :spawning_tool_call, foreign_key: { to_table: :tool_calls }, null: true
add_column    :chats, :agent_name,  :string
add_column    :chats, :depth,       :integer, default: 0, null: false
add_column    :chats, :status,      :string,  default: "pending", null: false
add_column    :chats, :goal,        :text
add_column    :chats, :pipeline_id, :string, index: true          # §7.5, nullable
add_index     :chats, :status
add_check_constraint :chats, "parent_id IS NULL OR spawning_tool_call_id IS NOT NULL",
                     name: "non_root_chats_require_spawning_tool_call"
add_column    :messages, :tool_success, :boolean                  # clean breaker queries
```

`spawning_tool_call` is load-bearing twice: **lineage** (from any delegation decision into the child's transcript, and back up) and the **resume routing key** (§7.3) — hence required on every non-root chat.

### 5.2 Model & status state machine

```ruby
class Chat < ApplicationRecord
  acts_as_chat
  belongs_to :user                                  # every chat has an owner; sub-chats copy the
                                                    # root's user at find_or_spawn (§7.2) so
                                                    # tree-wide queries and ToolContext stay one read
  belongs_to :parent, class_name: "Chat", optional: true
  belongs_to :spawning_tool_call, class_name: "ToolCall", optional: true
  has_many   :sub_chats, class_name: "Chat", foreign_key: :parent_id, dependent: :destroy

  enum :status, { pending: "pending", running: "running", blocked: "blocked",
                  awaiting_confirmation: "awaiting_confirmation",
                  awaiting_input: "awaiting_input", paused: "paused",
                  completed: "completed", failed: "failed", halted: "halted",
                  closed: "closed" }

  RESUMABLE = %w[awaiting_confirmation awaiting_input paused blocked].freeze
  def resumable? = RESUMABLE.include?(status)

  def close!                                        # host/user action — terminal archival (v2.2)
    transaction { tree.each { |c| c.update!(status: :closed) unless c.status.in?(%w[completed failed]) } }
  end

  def root      = parent ? parent.root : self
  def tree      = [self] + sub_chats.flat_map(&:tree)
  def tree_cost = tree.sum { _1.cost.total }
end
```

```
pending → running → completed
                  → failed                          llm_error | circuit_open | max_steps | max_depth
                  → halted                          interrupt :halt (or fence supersession sweep)
                  → awaiting_confirmation ⇄ running  gate (§9.2)
                  → awaiting_input        ⇄ running  elicitation (§9.3)
                  → paused                ⇄ running  interrupt :pause
                  → blocked               ⇄ running  a descendant suspended (§7.2)
blocked → failed | halted                            TTL expiry, halt, supersession sweep
any resumable state (awaiting_* / paused / blocked)
        → closed                                     host/user closes the run — terminal (v2.2)
```

**`closed` semantics:** an explicit archival state set by the host (`chat.close!` — typically "the user closed this conversation/run"). Closing a root closes the whole parked tree, like a halt sweep. **Only non-closed, resumable chats may resume**: a resume enqueued against a closed chat is refused with no state writes — see §6.1 and §10.1.

**Tree invariant:** at most one chat in a tree is `awaiting_confirmation`/`awaiting_input` (the owner of the pending action); every ancestor above it is `blocked`. "Everything a human must act on" is `WHERE status IN ('awaiting_confirmation','awaiting_input')` — no tree-walking.

### 5.3 TrajectoryProjection

```ruby
# Message rows → domain steps:
#   assistant + tool_calls        → Thought(content) + Action(per tool_call)
#   role :tool                    → Observation(success: message.tool_success)
#   assistant, no tool_calls      → FinalAnswer (terminal) | Thought (mid-loop)
class TrajectoryProjection
  def self.from(chat)
    Domain::Trajectory.new(goal: chat.goal, depth: chat.depth,
                           steps: map_steps(chat.messages.order(:created_at)))
  end
end
```

Projection validation runs the §4.3 invariants; a resuming job runs it first to detect torn history from fence-overlap windows (§8.2).

---

## 6. The Loop — Canonical Listing

One agent's run, all checkpoints in place. This is the single authoritative version; the per-iteration anatomy follows in §6.2.

### 6.1 `RunAgent`

```ruby
module ReAct::Application
  class RunAgent
    include Dry::Monads[:result, :do]
    include Import["registry", "breaker", "gate", "session_factory", "signal_factory"]

    # Entry for root runs, resume runs, and descent re-entries alike.
    # → Success(RunOutcome::Completed | RunOutcome::Suspended) | Failure[reason, msg]
    def call(chat:, run_at:, decision: nil)
      config = registry.agent_config_for(chat)
      signal = signal_factory.call(root_chat_id: chat.root.id, run_at: run_at)

      yield ensure_open(chat)                         # closed chats never run/resume (v2.2) — no writes
      yield acquire_fence(signal)                     # CAS: stale delivery exits silently (§8.2)
      yield check_depth(chat, config.policy)
      yield route_decision(chat, decision) if decision   # descend to pending chat; apply (§7.3)

      advance(chat, config, signal)
    end

    private

    def advance(chat, config, signal)
      chat.running!
      session = session_factory.call(chat, config:, gate:, signal:)   # halt-capable adapters wired in
      yield session.first_or_continue                  # ask(goal) on fresh chat, else complete

      loop do
        projection = TrajectoryProjection.from(chat)

        case signal.status                                            # ① fence + intent
        in :superseded then return exit_superseded(chat)              #    NO state writes — §8.2 rule 3
        in :halt       then chat.halted!; return Failure[:interrupted, "halted"]
        in :pause      then chat.paused!; return suspended(chat, :paused)
        in :run        then nil
        end

        return complete!(chat) if projection.finished?
        yield check_budget(projection, config.policy)                 # ② max_steps
        yield breaker.check_run(projection, config.policy)            # ③ run-level circuit

        case chat.reload.status                                       # ④+⑤ set by adapters mid-heartbeat
        in "awaiting_confirmation" | "awaiting_input"                 #   gate / AskUser suspended (§9)
          return suspended(chat, chat.status.to_sym, pending: chat)
        in "blocked"                                                  #   a descendant suspended (§7.2)
          return suspended(chat, descendant_pending_reason(chat), pending: pending_descendant(chat))
        else nil
        end

        yield session.continue                                        # heartbeat: one more turn
      end
    end

    def ensure_open(chat)
      chat.root.closed? ? Failure[:closed, "chat #{chat.root.id} is closed"] : Success()
    end
    def complete!(chat)   = (chat.completed!; Success(RunOutcome::Completed.new(chat_id: chat.root.id)))
    def suspended(chat, reason, pending: nil)
      Success(RunOutcome::Suspended.new(chat_id: chat.root.id, reason:, pending_chat_id: pending&.id))
    end
    def exit_superseded(chat)   # loser's own logging only — successor owns the row
      Failure[:interrupted, "superseded by newer run"]
    end
  end
end
```

Host-side consumption is a single pattern match over `EnvelopeBuilder.(result)` — see §8.1.

### 6.2 Per-iteration anatomy (the heartbeat)

`acts_as_chat` wants to own the loop — one `ask` normally auto-executes tools and continues until the model stops. We reclaim per-iteration control with ruby_llm's tool **halt**: after each tool executes (its ToolCall and `:tool` message already persisted by the gem), the adapter halts instead of letting the model auto-continue, so control returns to `RunAgent`, which routes — re-enter (`session.continue` → `chat.complete`), suspend, or abort. One iteration therefore is:

```
session.continue → model emits Thought (assistant text) + tool call
                 → gem persists assistant message + ToolCall row
                 → RubyLlmToolAdapter#execute:
                     · build ToolContext(chat:, user: chat.user, agent_name:, depth:)
                     · tool.allowed?(context) FIRST (§9.2) — authorization; false ⇒
                       error observation "not authorized", nothing executes, no gate
                     · gate check (§9.2) — suspend before any side effect
                     · per-tool breaker check — open ⇒ error observation, model reroutes
                     · run the Ports::Tool under step_timeout — call(context:, **args)
                     · persist tool_success; HALT
                 → control back in RunAgent's loop for checkpoints ①–⑤
```

Assistant text without a tool call = FinalAnswer (or, mid-loop, a bare Thought — the session nudges continuation). Thought capture: the assistant's natural preamble text before each tool call *is* the Thought; a `think` pseudo-tool is the fallback for terse models. For providers without function calling, a text-format ReAct parser (`Thought:/Action:` lines with a stop sequence at `Observation:`) sits behind the same `ChatSession` port — nothing above the port changes.

### 6.3 Two-tier error model

| Failure mode | Result | Effect |
|---|---|---|
| Tool returns `Failure[:tool_error, msg]` | `Observation(success: false)` | Feedback — model replans |
| Unknown tool / invalid args / timeout | `Observation(success: false)` | Feedback — model replans |
| Per-tool breaker open | `Observation(success: false)` ("disabled — use another approach") | Feedback — model reroutes |
| User denies a gated action | `Observation(success: false)` ("User denied: …") | Feedback — a detour, not a crash |
| `allowed?` returns false | `Observation(success: false)` ("not authorized for tool 'x'") | Feedback — model reroutes; never asks the human |
| Run/resume on a closed chat | `Failure[:closed]` | Refused — no state writes |
| Sub-agent hard failure | `Observation(success: false)` (child envelope, status ≠ completed) | Feedback — parent replans |
| Sub-agent suspension | **Cascade** (§7.2) — parent `blocked`, no observation | Not feedback: an unfinished action |
| LLM transport error | `Failure[:llm_error]` | Abort |
| `max_steps` / `max_depth` / run-level breaker / halt | `Failure[...]` | Abort |

This mirrors ruby_llm's own convention (recoverable tool errors returned as `{error: …}`, unrecoverable raised) lifted into `Result`.

---

## 7. Multi-Agent: Delegation Tree & Cascade

### 7.1 Topology position

The **tree is the only primitive**. Supervisor/worker pools are emergent (an orchestrator with N `AgentTool`s). Pipelines are a composition layer (§7.5). Peer handoff is tail delegation (the parent's remaining job is returning the child's answer verbatim). Group chat/blackboard is **rejected**: shared mutable context destroys context isolation and the linear per-chat transcript that the projection, breaker, and audit story all depend on.

**Awareness doctrine (normative):** *agents are aware of each other only as tool interfaces (downward) and envelopes (upward); all lateral coordination is lifted to the nearest common ancestor.* A parent knows a child only as slot-3 tool metadata — never its model, tools, prompt, or transcript (interface knowledge, not implementation knowledge — LSP). A parent learns what a child did only from the marshalled envelope. Siblings never communicate: B needs A's output ⇒ the orchestrator reads A's envelope, reasons (a Thought), and composes what B needs into B's goal string. Two agents constantly needing each other's context is a restructuring smell, not a reason for a lateral channel. Permitted soft awareness: self-identity (inject "you are a sub-agent; your answer returns to an orchestrating agent, not a human" into leaf ROLE slots). Rejected for v2: dynamic discovery — static registration keeps "which agent can reach which destructive capability" a code-reviewable property of configs.

**Sequential-delegation invariant (normative, load-bearing):** an agent may have at most one child in flight. Consequence: at most one `awaiting_*` chat per tree — which is what permits singular `pending_*` envelope fields and a single-path resume descent. `RunAgent` raises `Errors::ConcurrentDelegation` on violation. Parallel fan-out breaks pendings, descent, fence, and breaker at once — deferred as a whole (§13).

### 7.2 `AgentTool` — delegation, re-entrancy, cascade

```ruby
class AgentTool < Domain::Ports::Tool
  # Built by the Agent Registry from a registered definition — never hand-wired.
  def initialize(agent_ref:, description: nil, registry: ReAct.agents)
    @agent_ref, @registry = agent_ref, registry
    @description = description || registry.description_for(agent_ref)   # slot-3 override point (§4.5)
  end

  def name         = @agent_ref.to_s
  def confirmable? = false     # delegating is safe; the child's tools carry the risk (§9.2).
                               # Flag a specific composition true to gate ENTERING a sensitive agent.

  def call(goal:, parent_chat:, spawning_tool_call:)
    config = @registry.resolve(@agent_ref).to_config       # LAZY — resolved at call time (§4.5)
    child  = find_or_spawn(goal, parent_chat, spawning_tool_call, config)

    case Application::RunAgent.new.call(chat: child, run_at: current_fence_value)
    in Success(RunOutcome::Completed)      then Success(marshal_envelope(child))   # §10.4
    in Success(RunOutcome::Suspended => s) then Propagate[s]        # cascade — loop signal, NOT model feedback
    in Failure[reason, msg]                then Failure[:tool_error, "sub-agent failed (#{reason}): #{msg}"]
    end
  end

  private

  # Idempotent by spawning_tool_call — a resume descent MUST land on the existing child.
  def find_or_spawn(goal, parent_chat, spawning_tool_call, config)
    Chat.find_by(spawning_tool_call:) ||
      Chat.create!(model: config.model, parent: parent_chat, spawning_tool_call:,
                   user: parent_chat.user,                       # owner copied down the tree (v2.2)
                   agent_name: config.name, goal:, depth: parent_chat.depth + 1, status: :pending)
  end
end
```

Child gets `goal` only — context isolation is auditable (the child's first user message is literally the goal string). A child's *hard failure* is feedback (observation); a child's *suspension* is an unfinished action, so it cascades: the adapter flips the parent chat to `blocked` and halts; the parent's loop returns `Suspended`; repeat to the root.

### 7.3 Cascade up, descent down

**Up:** grandchild's gate fires ⇒ it holds `awaiting_confirmation`; every ancestor is frozen mid-action too (its `delegate_*` ToolCall persisted, no tool-result message — the same shape as a gated tool; that symmetry is the design) and flips `blocked`. The root job emits one root-addressed envelope and dies:

```ruby
{ status: :awaiting_confirmation,
  message: "ops_agent → db_worker wants to run archive_records(scope: '2019-*')",
  options: [{ label: "Approve", value: "approve" }, { label: "Deny", value: "deny" }],
  chat_id: root.id,                                   # the ONLY resume handle
  pending_chat_id: db_worker.id, chain: ["orchestrator", "ops_agent", "db_worker"],
  pending_tool: "archive_records", pending_args: { scope: "2019-*" } }
```

**Down:** resume = fresh job (`decision:` present, fresh `run_at` — the root-scoped fence covers the whole descent, so a double-clicked approve cannot run two). `route_decision` re-invokes the pending delegation; `find_or_spawn` lands on the existing child via `spawning_tool_call` — the lineage FK is the resume routing table. The descent walks `blocked` chats (each flips back to `running`) to the single `awaiting_*` chat and applies the decision: **approve** ⇒ execute the persisted pending ToolCall with **frozen args** (re-invoking the model here is prohibited — layers of re-prompting must never mutate approved arguments); **deny** ⇒ inject the denial observation. Then the stack unwinds naturally: the deepest chat runs to completion, its envelope becomes its parent's tool result, and so on up. No bespoke descent machinery — the original delegation path replayed, idempotent by find-or-spawn. A deny three levels down steers the tree (deepest chat replans), it doesn't kill it.

### 7.4 `awaiting_input` rides the identical cascade

A question bubbles exactly like a confirmation: child suspends `awaiting_input`, ancestors `blocked`, the root envelope carries the question + model-proposed `options` + `chain`; the user's answer descends as the decision and lands as a user message in the pending chat. Consequence: the leaf zero-elicitation-budget default (§9.3) is a *choice*, not a necessity — grant leaf budgets deliberately; each bubble is a full park/resume round trip.

### 7.5 Pipelines (composition, not a primitive)

Stage-to-stage flows are `Result` piping over root-level runs — each stage its own root chat sharing a `pipeline_id`:

```ruby
def call(goal)
  extract  = yield run(:extractor, goal)
  analysis = yield run(:analyst,   compose_goal(extract))    # envelope **data → next goal
  yield        run(:writer,    compose_goal(analysis))
end
```

Whichever stage suspends, `yield` short-circuits and the pipeline parks at that index; resume re-runs the pipeline job, completed stages found by `pipeline_id` + `agent_name` are skipped, the suspended stage resumes via §7.3. Cross-stage data flows through envelopes only — the awareness doctrine, horizontally.

---

## 8. Execution Model — Job-Owned, Fence-Protected

### 8.1 The job (host-app territory)

The module ships **no controllers, no routes**. The unit of execution:

```ruby
class AgentRunJob < ApplicationJob
  queue_as :agents

  # run_at is REQUIRED — the fencing token. Always Time.current.to_f at ENQUEUE time.
  # A retried job keeps its ORIGINAL run_at, so a newer run can supersede the retry.
  def perform(chat_id:, run_at:, decision: nil)
    chat     = Chat.find(chat_id)
    envelope = ReAct.run(chat:, run_at:, decision:)   # facade → RunAgent → EnvelopeBuilder

    case envelope[:status]                                 # hardcoded host handling — not the module's concern
    in :completed                          then Notifier.done(chat, envelope)
    in :awaiting_confirmation | :awaiting_input then Broadcast.request_human(chat, envelope)
    in :failed                             then Alerting.agent_failed(chat, envelope)
    in :halted | :paused                   then nil
    end
  end
end
```

**Resume is just another enqueue** with `decision:` and a fresh `run_at` — the fresh token automatically supersedes any zombie. How the human's decision reaches the host (controller, console, React posting to a host route) is out of scope; the module's contract is the envelope in, the job arguments out.

### 8.2 The `run_at` fence

Solves duplicate deliveries, retries after deploys, double-clicked resumes, zombie jobs mid-LLM-call. Key: `re_act:chat:#{root_chat_id}:run_at` — root-scoped so one fence governs the tree (superseding the orchestrator stands down every sub-agent loop; descents included).

1. **Job start — CAS:** write my `run_at` only if `>=` cached; if the cache holds a later value, exit immediately (stale delivery). Lua or `WATCH/MULTI` closes the read-modify-write race.
2. **Checkpoint ① every iteration** (and adapter pre-execution): `cached > my_run_at ⇒ superseded`.
3. **Superseded exit discipline:** the loser **writes no state it no longer owns** — no status flips, no messages, no cache writes. Its envelope (`halted`, `reason: :superseded`) is for its own logging only.

Pause/halt intent lives alongside in `re_act:chat:#{root_id}:signal = "halt"|"pause"` — the fence handles *takeover*, the signal handles *user intent*; one `MGET` per iteration. Adapter: `RedisFenceSignal.new(root_chat_id:, run_at:)` — `run_at` required at the type level. `NullSignal`/`AtomicSignal` for tests/CLI.

**Timing caveat:** checks run *between* iterations (never orphan an Action without its Observation), so a superseded job may overlap its successor for up to one `step_timeout`-bounded call. Rule 3 plus the successor's opening projection-invariant pass (§5.3) is the mitigation for that window.

### 8.3 Interrupt semantics

| Signal | Outcome | Resumable? |
|---|---|---|
| `:pause` | `paused` chat, `Suspended(:paused)` | Yes — enqueue with fresh `run_at`, no decision needed |
| `:halt`  | `halted` chat, `Failure[:interrupted]` | No — terminal; while `blocked`, a sweep marks the whole chain (no in-flight job to signal, only rows) |

### 8.4 Lifecycle guards

- **`confirmation_ttl`:** a parked tree must not rot. A sweeper (or the next fence-checked job) applies **deny-by-timeout** with a distinguishable observation ("approval expired after 24h"); the tree unwinds through the normal deny path, terminal envelope notes the expiry.
- **Approval authority** (auto-approve below depth N / cost X / staging-only args) is deferred gate policy — the v2 cascade is dumb on purpose: every confirmable action bubbles to the root human.

---

## 9. Human-in-the-Loop: Prompts, Gate, Elicitation

### 9.1 System prompt assembly

`Prompt.system_for(config, tools)` composes fixed slots — never one hand-written blob:

```
1. ROLE          identity & goal framing                      required, per agent
2. REASONING     ReAct guidance: think before acting; read     framework, overridable
                 observations — including failed ones — as
                 information to reason about; replan or ask
3. TOOLS         names + descriptions + when-to-use            generated from registry
4. ELICITATION   when/how to ask the human                     REQUIRED, per agent (§9.3)
5. OUTPUT        finish contract; schema note if declared      generated from config
```

### 9.2 Confirmation gate

**When, precisely:** after the model *decides* to call a tool, before it *executes*. The assistant message + ToolCall row are already persisted (the decision is durable and auditable); the **first line of the adapter's `execute` is the gate check** — before any side effect. Suspend ⇒ nothing runs, chat flips `awaiting_confirmation`, halt, job returns the envelope and dies. Nothing survives in memory; approval is a fresh job.

**Which tools:** opt-in per tool via `confirmable?`, filtered by `Policy#confirmation_mode` (`:never` / `:confirmable_tools` default / `:all_actions`). Rule of thumb — flag anything **irreversible, externally visible, or money-spending**:

| Auto-run (default) | Confirm first (`confirmable? = true`) |
|---|---|
| Read-only: search, fetch, DB reads, calculations | Deletes/archives, bulk updates |
| Idempotent internal computation | Outbound side effects: email, Slack, webhooks, third-party writes |
| Retrieval from own systems; rendering | Payments, refunds, deploy/infra mutations |

**Authorization before confirmation (v2.2):** `allowed?(context)` is the *authorization* check — may this chat's `user` ever invoke this tool — evaluated before the gate on every execution (including gated re-execution during a resume descent: authorization is re-checked at execution time, so a permission revoked while a tree was parked still blocks the frozen ToolCall). It is Pundit-shaped by design: the default is `true`; sensitive tools override it against the context, e.g. `def allowed?(ctx) = ctx.user.can?(:send_account_email)` or delegate to a host policy object. The division of labor: **`allowed?` decides *whether the user may*; `confirmable?` decides *whether a human must approve this instance*.** An unauthorized call never reaches the gate — there is nothing to ask the human, so it becomes a recoverable observation ("not authorized for tool 'x'") and the model reroutes or reports. In sub-agent trees the context's `user` is the root's owner (copied down at spawn), so authorization is uniform tree-wide.

**Semantics:** approval attaches to the *specific pending ToolCall*, not the tool — the next call gates again (a per-run allowlist is a cheap v3 flag if re-prompting proves noisy). Approve ⇒ execute frozen args directly (never re-invoke the model — it could alter arguments between approval and re-call). Deny ⇒ recoverable observation; the model replans. Gate adapters: `SuspendingGate` (default — the cascade/§7.3 path) and `BlockingGate` (CLI/console, wraps a synchronous prompt) behind one port.

### 9.3 Elicitation prompt — required per agent

`AgentConfig` raises without one (§4.5). Rationale: elicitation is the highest-leverage, least-specified behavior an agent has; left implicit, models drift to *assuming* (guessed parameters — how a confirmable tool gets called with wrong args) or *over-asking* (suspending for things the transcript answers). The prompt is the behavioral contract for the `AskUser` tool / `awaiting_input` state; the mechanism is framework-provided, but *when to use it* is domain knowledge only the agent author has.

**Every elicitation prompt must answer four questions:** (1) the ask-vs-assume boundary — which parameters may be inferred, which must never be guessed; (2) the ask-before-act list — elicitation is upstream at *planning* time; the gate is a safety net at *execution* time; (3) options discipline — ≤ 4 mutually exclusive choices with concrete labels (this is what shapes `options` in the envelope), free text always allowed; (4) a budget (recommend 1–2; each ask is a full suspend/park/resume round trip) and the spent-budget fallback: proceed with explicit assumptions, listed in the final answer.

**Default template** (bracketed parts overridden per agent):

```text
ELICITATION POLICY
You may ask the user for input via the ask_user tool. Use it ONLY when:
- a required detail is missing and guessing wrong would waste work or cause harm:
  [e.g. "target environment, record scope, date range"]
- the goal is ambiguous between materially different outcomes
Never ask about: [things inferable from the goal/transcript]
When you ask: one question at a time; propose at most 4 mutually exclusive options,
each with a short label; accept free-text answers.
Budget: at most [N] questions per run. If spent, proceed with explicit, stated
assumptions and list them in your final answer.
Asking is planning-time; destructive actions are separately confirmed at execution
time — do not ask permission for actions the system will gate.
```

The last line prevents the redundant double-ask ("May I archive record 42?" → gate asks again). **Sub-agents default to budget 0** ("never ask; state assumptions in your answer") — the root's elicitation prompt owns human contact; escalation happens by the parent reading the child's stated assumptions. The cascade (§7.4) makes leaf budgets *possible*; grant them deliberately. The field stays required for sub-agents: an explicit budget-0 prompt is documentation, a missing one is an accident.

---

## 10. The Result Envelope

### 10.1 Shape

Every run — root, sub-agent, pipeline stage — returns one hash: `{ status:, message:, options:, **data }`.

```ruby
class AgentResult < Dry::Struct
  RESERVED_KEYS = %i[status message options].freeze

  class Option < Dry::Struct
    attribute :label, Types::NonBlank    # what the human sees
    attribute :value, Types::NonBlank    # what comes back through resume
  end

  attribute :status,  Types::Symbol.enum(:completed, :failed, :awaiting_confirmation,
                                         :awaiting_input, :paused, :halted, :closed, :running)
  attribute :message, Types::Coercible::String
  attribute :options, Types::Array.of(Option).default([].freeze)
  attribute :data,    Types::Hash.default({}.freeze)

  def to_h
    raise Errors::ReservedKeyCollision if (data.keys.map(&:to_sym) & RESERVED_KEYS).any?
    { status:, message:, options: options.map(&:to_h), **data.transform_keys(&:to_sym) }
  end
end
```

| status | terminal? | options | typical `data` |
|---|---|---|---|
| `completed` | yes | `[]` | `chat_id`, `cost`, agent-declared outputs |
| `failed` | yes | `[]` | `reason` (`:llm_error`/`:circuit_open`/`:max_steps`/`:max_depth`), `details` |
| `awaiting_confirmation` | resumable | Approve / Deny | `chat_id` (root), `pending_chat_id`, `chain`, `pending_tool`, `pending_args` |
| `awaiting_input` | resumable | model-proposed (or `[]`) | `chat_id`, `pending_chat_id`, `chain`, `question` |
| `paused` | resumable | Resume / Cancel | `chat_id` |
| `halted` | yes | `[]` | `chat_id`; `reason: :superseded` when fenced out |
| `closed` | yes | `[]` | `chat_id` — returned when a run/resume targets a closed chat (`EnvelopeBuilder` maps `Failure[:closed]`); also the host's own close acknowledgement |
| `running` | no | `[]` | `chat_id`, `step_count` — async polling only, never a sync return |

(`blocked` is a *chat* status, not an envelope status — the envelope always speaks from the root's perspective.)

### 10.2 `**data` rules

Flattened to top level, therefore reserved-key collisions **raise** — fail loudly, never silently overwrite. Framework-injected keys: `chat_id` (always — the resume/poll handle), `cost`, `reason`. Reserved option values: `approve`, `deny`, `resume`, `cancel`.

### 10.3 Structured outputs

An agent declaring `output_schema` (a `RubyLLM::Schema`) has its final turn run `with_schema`; parsed fields merge into `data`. A researcher declaring `{sources: [string], confidence: number}` returns `{status: :completed, message: "…prose…", options: [], sources: […], confidence: 0.8, chat_id: 91}`.

### 10.4 Sub-agent marshalling

`AgentTool` marshals the child's envelope into the parent's observation: `message` → observation text; `data` → JSON alongside (structured child output the parent can act on); child `status ≠ completed` (hard failure) → recoverable error observation including the status, so the parent distinguishes "child failed" from "child needed a human" when replanning. Child *suspension* never becomes an observation — it cascades (§7.2).

---

## 11. Cross-Cutting

### 11.1 SOLID map

| | Where enforced |
|---|---|
| **S** | `RunAgent` = loop control; adapter = one heartbeat's enforcement; `Trajectory` = derived state + invariants; each gate/signal/registry = one boundary |
| **O** | New tools/agents = registry entries; new providers/gates/signals = new adapters. The loop never changes |
| **L** | Any `Ports::Tool` — including a whole sub-agent — is substitutable; the loop cannot tell a calculator from an orchestrator. Shared examples enforce it |
| **I** | Four small ports (`Tool` 5 methods, `ChatSession` 2, `Gate` 1, `Signal` 1) |
| **D** | Application depends on ports; `ruby_llm`/Redis/AR live in infrastructure; wiring via dry-container, overridable in tests |

### 11.2 Gems

| Gem | Role |
|---|---|
| `ruby_llm` (+ Rails integration) | Provider-agnostic transport, native tool schemas, halt, persistence, tokens/cost |
| `dry-monads` | `Result` + Do notation: the pipeline, error taxonomy, public contract |
| `dry-struct` / `dry-types` | Value objects, projection, envelope; required-field policies |
| `dry-validation` | `ActionContract` for LLM-produced tool arguments |
| `dry-container` / `dry-auto_inject` | Registry (OCP), wiring (DIP), test seams |
| `ruby_llm-test` (dev) | Stubbed LLM responses |

### 11.3 Observability

Live transcripts via message `broadcasts_to` streams; a delegation tree renders by subscribing to root + children, nested under the `spawning_tool_call` anchor (exactly what a React or Turbo UI needs to know *where* to nest). `tree_cost` rolls up spend per run; a `max_cost` policy checkpoint slots in as ⑥ later since tokens are already columns. Every Thought, Action, Observation, and delegation edge is queryable SQL.

### 11.4 Testing

- **Domain:** property-style specs for projection invariants; breaker as pure function.
- **Application:** `RunAgent` against a scripted fake `ChatSession` — full outcome matrix of §6.3, budget/fence/cascade paths. No network.
- **Infrastructure:** adapter specs with `RubyLLM::Test`; shared examples double as LSP contract tests for every `Ports::Tool`.
- **Multi-agent:** two-level integration — depth guard at level 3, marshalling at level 2, cascade + descent round trip.
- **Elicitation evals:** per agent, one scenario where asking is correct and one where it's wrong — regression-pinning the boundary; a lint spec asserts the four contract elements are present in every registered elicitation prompt.

---

## 12. Delivery Plan

**Phase 0 — Spike** (`phase3_spike.rb`, throwaway). Eight asserts: (1) halt stops auto-continuation; (2) `chat.complete` re-enters; (3) final-turn detection; (4) suspend/resume across processes from DB alone; (5) child-chat run inside a parent's tool execution; (6) fence — older `run_at` exits without writes; (7) grandchild suspends → root envelope carries `chain`; approve descends via `spawning_tool_call`, frozen args execute, tree unwinds; (8) deny at depth 2 → deepest chat replans, tree completes. *Assert 1 is the riskiest assumption in the design; the pinned fallback is manual message management behind `ChatSession` — no port or envelope changes.* Must also resolve: how the executing tool obtains its own ToolCall row id (required for `spawning_tool_call`).

**Phase 1 — Domain core.** Types, steps, trajectory + invariants, policy, config, outcome, envelope, breaker, ports, errors. Zero infrastructure deps.

**Phase 2 — Loop.** `RunAgent` + `EnvelopeBuilder` + prompt slots against a fake `ChatSession`; fence/signal via `AtomicSignal`; full §6.3 matrix green.

**Phase 3 — ruby_llm integration.** Install generator + tree migration (§5.1); `ActsAsChatSession`, halt adapter, registry, `RedisFenceSignal`, gates; first real tools; live smoke test.

**Phase 4 — Delegation & cascade.** `AgentTool` (find_or_spawn, Propagate), `blocked`, descent, `AskUser`, TTL sweeper; asserts 7–8 as real integration specs.

**Phase 5 — Hardening.** Pipelines (§7.5), instrumentation (`ActiveSupport::Notifications`), elicitation evals, README, host-app generator for `AgentRunJob`.

---

## 13. Deferred / Rejected

| Item | Status | Reason |
|---|---|---|
| Parallel fan-out delegation | Deferred (own addendum) | Breaks singular pendings, single-path descent, fence and breaker semantics at once |
| Approval authority policies (auto-approve by depth/cost/env) | Deferred | Gate-policy concern; v2 cascade is deliberately dumb |
| Per-run tool allowlist after first approval | Deferred | Add if re-prompting proves noisy |
| Breaker half-open/cooldown across runs | Deferred | Needs repository-backed state; breakers are per-run |
| Cascading `awaiting_input` UX niceties (mid-tree answering) | Deferred | Mechanism exists (§7.4); product need unproven |
| Dynamic agent discovery (`list_agents`) | Rejected | Destroys code-reviewable capability audit |
| Group chat / blackboard topology | Rejected | Destroys context isolation and linear transcripts |
| `dependent: :destroy` vs orphaning sub-chat transcripts | Open | Product call — audit retention vs hygiene |
