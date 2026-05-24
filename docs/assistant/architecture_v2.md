# Assistant v2 — Architecture & Data-Flow Specification

> Status: **Retired on master, sunset by v3** (branch `hook-care-connect-v2-agent`)
> Source-of-truth code: `app/domains/assistant/` on `hook-care-connect-v2-agent`
> Companion doc on that branch: `app/domains/assistant/ARCHITECTURE.md`
> Related ADRs: 0011 (broadcast-on-add_message), 0013 (task-scoped agent architecture)
> Predecessor: [`architecture_v1.md`](architecture_v1.md) — supervisory LLM orchestrator + sub-agents
> Successor: [`architecture_v3.md`](architecture_v3.md) — DispatchAgent + ActorAgent with regex confirmation gate
> Design specs:
> - `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md`
> - `docs/superpowers/specs/2026-05-17-care-connect-v2-daily-overview-design.md`
> Sunset plan: `docs/superpowers/plans/2026-05-16-care-connect-v2-phase-9-sunset.md`

---

## 1. Purpose

Assistant v2 is the second-generation AI chat layer for Care Connect. It replaces v1's
*LLM-orchestrator-routes-to-LLM-sub-agents* pattern with a **deterministic Ruby pipeline + narrow
LLM seams**:

- **One classifier LLM call** per fresh turn (Mistral Small) to pick an intent
- **One field-extraction LLM call** per agent (structured-output schema) to lift parameters from
  free text
- **Plain-Ruby state-machine agents** — one per intent — that walk `:resolving → :confirming →
  :done`
- **A regex-only confirmation gate** (`BaseAgent.affirmative?` / `negative?`) — never an LLM
  decision
- **A dispatch table (`ToolExecutor`)** — one public method per action — that writes to
  ActiveRecord with no LLM in the loop

v2 was designed around the failure modes v1 exhibited under Mistral Small (`done = final`
ignored, infinite tool-loop re-entry, silent halts). It pushes the LLM to the *edges* of the
turn: classification and parameter extraction only. Routing, confirmation, mid-flow resumption,
and writes are deterministic.

Phase 9 sunset removed v2's production wiring from master (see `ADR 0013` and the sunset plan).
This document preserves the design so v3 evolution decisions remain grounded.

---

## 2. Top-level architecture

### 2.1 Component diagram

```mermaid
flowchart LR
    subgraph Browser
        UI[React chat UI]
    end

    subgraph ActionCable
        CH[Assistant::ChatChannel]
    end

    subgraph GoodJob[":assistant queue"]
        ASK[Assistant::ChatAskJob]
        HYD[Send*Job hydration jobs]
    end

    subgraph Domain["app/domains/assistant"]
        subgraph TurnPipeline["Deterministic turn pipeline"]
            R[AI::Router]
            IC[AI::IntentClassifier]
            P[AI::Planner]
            PD[AI::PlannerDecomposer]
            OV[AI::Overview]
            OOS[AI::OutOfScope]
            SS[AI::SessionStore]
            BR[AI::Broadcaster]
            FE[AI::FieldExtractor]
            TX[AI::ToolExecutor]
            SO[AI::SessionOrchestrator]
            OE[AI::OrderEditor]
        end

        subgraph TaskAgents["Plain-Ruby state-machine agents"]
            BA[BaseAgent]
            A1[AddOrderAgent]
            A2[CreateCustomerAgent]
            A3[FindCustomerAgent]
            A4[FinishSessionAgent]
            A5[IssueInvoiceAgent]
            A6[QueueCustomerAgent]
            A7[RemoveOrderAgent]
            A8[UpdateCustomerAgent]
            A9[WalkInSessionAgent]
        end

        subgraph Schemas["FieldExtractor schemas"]
            S1[CustomerCreateSchema]
            S2[CustomerQuerySchema]
            S3[CustomerUpdateSchema]
            S4[QueueCustomerSchema]
            S5[SessionSchema]
            S6[FinishSessionSchema]
            S7[AddOrderSchema]
            S8[RemoveOrderSchema]
            S9[IssueInvoiceSchema]
            S10[PlannerDecomposer schemas]
        end

        subgraph Models
            CHAT[(Assistant::Chat<br/>+ ai_session JSONB)]
            MSG[(Assistant::Message)]
            TC[(Assistant::ToolCall)]
            AIM[(Assistant::AIModel)]
        end
    end

    subgraph DB["(Tenant Postgres schema)"]
        CR["(Customer::Record)"]
        PP["(Provider::Profile)"]
        EV["(Calendar::Event)"]
        ORD["(Commerce::Order)"]
        OI["(Commerce::OrderItem)"]
        CS["(Catalog::Service)"]
        CP["(Catalog::Product)"]
    end

    subgraph LLM[LLM provider]
        MS[Mistral Small]
    end

    UI -- ask payload --> CH
    CH -- perform_later --> ASK
    CH -- on subscribe --> HYD
    HYD --> CH

    ASK --> R
    R --> SS
    R --> IC
    R --> P
    R --> OV
    R --> OOS
    R --> A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9

    IC -.-> MS
    FE -.-> MS
    PD -.-> MS
    OV -.-> MS

    A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9 --> FE
    A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9 --> BA
    FE --> Schemas
    P --> PD
    P --> SS

    R --> TX
    P --> TX

    TX --> SO
    TX --> OE
    SO --> EV & ORD
    OE --> ORD & OI
    TX --> CR & PP

    OV --> EV & CR & ORD

    R --> BR
    BR --> CHAT
    BR --> MSG
    MSG -- after_commit --> CH
    CH -- broadcast_to(account) --> UI

    SS <--> CHAT
```

### 2.2 Module responsibilities

| Module | Type | Responsibility |
|---|---|---|
| `Assistant::ChatChannel` | ActionCable channel | WebSocket. `subscribed` fires four hydration jobs; `ask(data)` broadcasts `thinking: true` and enqueues `ChatAskJob`. |
| `Assistant::ChatAskJob` | GoodJob (`:assistant`) | Resolves `Account`, sets `Current.*`, 1h idle-expires the `Chat`, calls `AI::Router.new(chat).route(message)`. |
| `Assistant::AI::Router` | PORO (no LLM) | The traffic cop. Resumes mid-plan, resumes mid-agent, or classifies a fresh turn and dispatches. **Single rescue site for `NeedsClarification`.** |
| `Assistant::AI::IntentClassifier` | LLM (Mistral Small) | One call per fresh turn. Returns `{intent:}` or `{intent: :multi, intents: […]}`. Code-fence-tolerant; falls back to `:out_of_scope` on parser error. |
| `Assistant::AI::FieldExtractor` | LLM (Mistral Small) | Per-agent structured-output schema → parameters hash. Called from inside each agent's `resolving` state. |
| `Assistant::AI::Planner` | PORO + LLM (via `PlannerDecomposer`) | Multi-intent orchestrator. Single plan-level confirmation, then runs each task via `advance_with_params`, threading customer code forward. |
| `Assistant::AI::PlannerDecomposer` | LLM (Mistral Small) | Splits a multi-intent message into `[{agent:, params:}]` tasks, in execution order. |
| `Assistant::AI::Agents::*` | PORO state machines | Nine intent-scoped agents. Each walks `:resolving → :confirming → :done`. No LLM owned by the agent — only used via `FieldExtractor`. |
| `Assistant::BaseAgent` | PORO base | `affirmative?` / `negative?` regex matchers; `advance` contract; `advance_with_params` planner entry point; `serialize` / `restore` for round-tripping through `ai_session`. |
| `Assistant::NeedsClarification` | Exception | Structured error raised by an agent's resolution methods when input is ambiguous. Carries `reply` + `agent_state`. |
| `Assistant::AI::SessionStore` | Module | The **only** writer of `assistant_chats.ai_session`. Keys symbolised on read, stringified on write. |
| `Assistant::AI::ToolExecutor` | PORO dispatch table | One public method per action — writes via ActiveRecord. Returns `Result(ok:, payload:, error:)`. Catches AR validation errors only. |
| `Assistant::AI::SessionOrchestrator` | Pure-Ruby transaction | `start!` and `finish!` for walk-in sessions. Reusable from controller/console. |
| `Assistant::AI::OrderEditor` | Pure-Ruby helper | `add!` / `remove!` line items on `Commerce::Order`. |
| `Assistant::AI::Overview` | Pure-Ruby AR + narration LLM | Read-only daily snapshot: waiting list, walk-ins, new customers vs 7-day avg, orders summary. Mistral narrates; deterministic Ruby fallback on any LLM failure. |
| `Assistant::AI::OutOfScope` | Module | Fixed string replies for refused intents (delete, export, payment capture). |
| `Assistant::AI::Broadcaster` | Module | The **single seam** for user-visible assistant turns. `chat.add_message(role: :assistant, content:)` — fans out via `Message#after_commit` (see ADR 0011). |
| `Assistant::Chat` | AR | `ai_session` JSONB column carries state between turns. |
| `Assistant::Message` | AR | `after_commit :broadcast_to_account` for parent-chat assistant + user messages. |

### 2.3 Source layout

```
app/domains/assistant/
├── ai_agents/assistant/
│   ├── base_agent.rb                 # state-machine base
│   ├── needs_clarification.rb        # structured ambiguity exception
│   ├── ai/
│   │   ├── router.rb                 # dispatch + resume
│   │   ├── intent_classifier.rb      # LLM classifier (11 intents)
│   │   ├── field_extractor.rb        # per-schema structured extraction
│   │   ├── field_extractor/
│   │   │   ├── customer_create_schema.rb
│   │   │   ├── customer_query_schema.rb
│   │   │   ├── customer_update_schema.rb
│   │   │   ├── queue_customer_schema.rb
│   │   │   ├── session_schema.rb
│   │   │   ├── finish_session_schema.rb
│   │   │   ├── add_order_schema.rb
│   │   │   ├── remove_order_schema.rb
│   │   │   └── issue_invoice_schema.rb
│   │   ├── planner.rb                # multi-intent driver
│   │   ├── planner_decomposer.rb     # multi-intent LLM decomposer
│   │   ├── planner_decomposer/
│   │   │   ├── plan_schema.rb
│   │   │   └── task_item_schema.rb
│   │   ├── session_store.rb          # ai_session JSONB R/W
│   │   ├── tool_executor.rb          # action dispatch table
│   │   ├── session_orchestrator.rb   # walk-in start!/finish! transactions
│   │   ├── order_editor.rb           # line-item add/remove
│   │   ├── overview.rb               # daily ops snapshot
│   │   ├── out_of_scope.rb           # fixed refusals
│   │   ├── broadcaster.rb            # assistant-message seam
│   │   └── agents/
│   │       ├── add_order_agent.rb
│   │       ├── create_customer_agent.rb
│   │       ├── find_customer_agent.rb
│   │       ├── finish_session_agent.rb
│   │       ├── issue_invoice_agent.rb
│   │       ├── queue_customer_agent.rb
│   │       ├── remove_order_agent.rb
│   │       ├── update_customer_agent.rb
│   │       └── walk_in_session_agent.rb
├── channels/assistant/chat_channel.rb
├── jobs/assistant/
│   ├── base_job.rb
│   ├── chat_ask_job.rb
│   └── send_*_job.rb (5 hydration jobs)
└── models/assistant/
    ├── chat.rb                       # + ai_session JSONB
    ├── message.rb
    ├── tool_call.rb
    └── ai_model.rb
```

---

## 3. Turn pipeline (the main flow)

Every staff message walks this path. The Router is the single entry point and the single rescue
site for `NeedsClarification`. Everything else is pure Ruby except the explicit LLM seams.

### 3.1 Pipeline flowchart

```mermaid
flowchart TD
    A[Staff message in React UI] --> B[ChatChannel#ask data]
    B --> B1[broadcast thinking:true to account]
    B --> C[ChatAskJob.perform_later account_id, data]

    C --> D[ChatAskJob#perform]
    D --> D1[Account.find, Current.* set]
    D1 --> D2{idle > 1h?}
    D2 -- yes --> D3[status_closed! prior chat,<br/>new Chat]
    D2 -- no --> E[AI::Router.new chatai.route message]
    D3 --> E

    E --> E1[assert_tenant!<br/>Apartment.current == account.tenant_name]
    E1 --> E2[SessionStore.load chat → @session]

    E2 --> F{session.active_plan?}
    F -- yes --> F1[Planner.new chat.resume message] --> END
    F -- no --> G{session.active_agent?}

    G -- yes --> G1[run_agent TASK_MAP a, msg, agent: a, state: agent_state] --> END
    G -- no --> H[IntentClassifier.classify message<br/>Mistral Small]

    H --> I{intent}
    I -- :multi --> I1[Planner.new chat.plan message, intents] --> END
    I -- :overview --> I2[Overview.report chat<br/>4 AR queries + Mistral narration<br/>+ deterministic fallback] --> I3[Broadcaster.assistant] --> END
    I -- :out_of_scope --> I4[OutOfScope.respond] --> I5[Broadcaster.assistant] --> END
    I -- task intent --> I6{TASK_MAP keyfound?}
    I6 -- no --> I4
    I6 -- yes --> J[run_agent agent_class, msg, agent: sym]

    J --> J1[agent = AgentClass.new state]
    J1 --> J2[result = agent.advance user_message]
    J2 -.->|raises| K[NeedsClarification]
    J2 --> L{result.shape}

    L -- mid-workflow<br/>{reply, agent_state} --> L1[SessionStore.save active_agent, agent_state]
    L1 --> L2[Broadcaster.assistant reply] --> END

    L -- {action, params, done:true, summary} --> M[ToolExecutor.run action, params]
    M --> M1{Result.ok?}
    M1 -- yes --> M2[SessionStore.clear! active_agent]
    M2 --> M3[Broadcaster.assistant summary] --> END
    M1 -- no --> M4[Broadcaster.assistant summary + error] --> END

    L -- {reply, done:true, summary} --> N[SessionStore.clear! active_agent]
    N --> N1[Broadcaster.assistant reply] --> END

    K --> K1[SessionStore.save active_agent: sym,<br/>agent_state: e.agent_state]
    K1 --> K2[Broadcaster.assistant e.reply] --> END

    END[Assistant::Message inserted] --> Z[Message after_commit<br/>broadcast_to_account]
    Z --> Z1[ChatChannel.broadcast_to account]
    Z1 --> Z2[React UI renders reply]
```

### 3.2 Pipeline step reference

| # | Step | Code | Effect |
|---|---|---|---|
| 0 | Subscribe | `ChatChannel#subscribed` | Streams `current_account` + `current_tenant`; fires 4 hydration jobs. |
| 1 | Staff sends | `ChatChannel#ask` | Broadcasts `thinking: true`; enqueues `ChatAskJob`. |
| 2 | Job picks up | `ChatAskJob#perform` | Sets `Current.*`. Idle-expires `Chat` after 1h. |
| 3 | Route entry | `AI::Router#route` | `assert_tenant!`; load `ai_session`. |
| 4 | Resume branch | `@session[:active_plan]` / `[:active_agent]` | Resume Planner or last agent; **skip classification entirely**. |
| 5 | Classify | `IntentClassifier.classify` | One Mistral Small call. Output strictly JSON. Markdown fences stripped defensively. |
| 6a | Dispatch — single intent | `TASK_MAP[intent]` | New agent instance, `advance(msg)`. |
| 6b | Dispatch — `:multi` | `Planner#plan` | `PlannerDecomposer` → tasks → broadcast plan summary → wait for "yes". |
| 6c | Dispatch — `:overview` | `Overview.report` | Read-only AR snapshot; narrated; **does NOT clear `active_agent`**. |
| 6d | Dispatch — `:out_of_scope` | `OutOfScope.respond` | Fixed-string refusal. |
| 7 | Agent advance | `AgentClass#advance` | State-machine step. Returns one of three shapes, or raises `NeedsClarification`. |
| 8 | Handle result | `Router#handle_result` | Persist `agent_state`, clear it, or run `ToolExecutor`. |
| 9 | Execute action | `ToolExecutor.run` | One public method per action. AR write. Returns `Result`. |
| 10 | Broadcast | `Broadcaster.assistant` | `chat.add_message(role: :assistant, content:)` → `after_commit` → ActionCable. |

### 3.3 Router branch semantics

```ruby
def route(user_message)
  assert_tenant!

  return Planner.new(@chat).resume(user_message) if @session[:active_plan]
  return resume_active_agent(user_message)       if @session[:active_agent]

  classification = classify(user_message)
  dispatch(classification, user_message)
end
```

Three mutually-exclusive branches, evaluated top to bottom:

1. **Mid-plan** — `active_plan` present → Planner resumes (own confirmation, own iteration).
2. **Mid-agent** — `active_agent` present → re-instantiate that agent with persisted state, call
   `advance(user_message)`. **No classification.**
3. **Fresh turn** — call `IntentClassifier`, dispatch by symbol.

Short-circuits that bypass `TASK_MAP`:

- `:multi` → `Planner.plan`
- `:overview` → `Overview.report` (read-only — never touches `active_agent`)
- `:out_of_scope` → `OutOfScope.respond`

`IntentClassifier::INTENTS` has **11 entries**: 9 task intents + `:overview` + `:out_of_scope`.
The first 9 map 1:1 to `Router::TASK_MAP`.

---

## 4. Agent contract — `:resolving → :confirming → :done`

Every task agent is a plain-Ruby state machine inheriting from `Assistant::BaseAgent`. The base
class enforces the contract and provides the regex confirmation matchers.

### 4.1 State diagram (canonical agent)

```mermaid
stateDiagram-v2
    [*] --> resolving : new(state={}) — fresh turn
    [*] --> confirming : advance_with_params (Planner entry)
    resolving --> resolving : NeedsClarification raised\n(persisted via Router rescue)
    resolving --> confirming : FieldExtractor success +\nall entities resolved
    confirming --> done : affirmative? → emit {action, params, done: true}
    confirming --> resolving : negative? → "what should I change?"
    confirming --> confirming : neither → "reply yes or no"
    done --> [*]
```

### 4.2 Return shapes

Every call to `advance(user_message)` returns **one of three shapes**:

| Shape | Meaning | Router behaviour |
|---|---|---|
| `{reply:, agent_state:}` | Mid-workflow — ask the user something | `SessionStore.save(active_agent:, agent_state:)`; broadcast `reply`. |
| `{action:, params:, done: true, summary:}` | Ready to execute | `ToolExecutor.run(action, params)`; clear `active_agent`; broadcast `summary` (+ error if `Result.ok? == false`). |
| `{reply:, done: true, summary:}` | Finished without an AR write (e.g. `FindCustomerAgent`) | Clear `active_agent`; broadcast `reply`. |

A fourth implicit shape — `raise NeedsClarification.new(reply:, agent_state:)` — bubbles up
through `advance` to `Router#run_agent`, which rescues it and persists the state.

### 4.3 Confirmation is regex-only

```ruby
class Assistant::BaseAgent
  AFFIRMATIVE = /\A(yes|y|confirm|go ahead|ok|okay|sure|yep|yup|proceed)\b/i.freeze
  NEGATIVE    = /\A(no|n|cancel|stop|change|edit|abort)\b/i.freeze

  def self.affirmative?(msg) = msg.to_s.strip.match?(AFFIRMATIVE)
  def self.negative?(msg)    = msg.to_s.strip.match?(NEGATIVE)
end
```

This is the v2 design's load-bearing safety invariant: the LLM never decides whether a write
should happen. It only classifies intent and extracts fields. The transition from
`:confirming → :done` happens *if and only if* `BaseAgent.affirmative?` matches.

### 4.4 Round-tripping through `ai_session`

```ruby
def serialize
  { state: @state, collected: @collected }.merge(extra_serialize)
end
```

- `state` — the Ruby symbol `(:resolving | :confirming | :done)`
- `collected` — extracted fields hash
- `extra_serialize` — agent-specific cache (e.g. resolved `@customer`, `@provider`, `@services`)

On the next turn, `BaseAgent.new(state)` reads the JSONB, `deep_symbolize_keys` the top level,
restores `@state` and `@collected`, then `restore(state)` lets the subclass rehydrate its cached
entities. This makes mid-turn agents fully serialisable and stateless across job invocations.

### 4.5 The agents

| Intent | Class | Action emitted | Notes |
|---|---|---|---|
| `create_customer` | `CreateCustomerAgent` | `:create_customer` | Resolve → confirm → write. |
| `update_customer` | `UpdateCustomerAgent` | `:update_customer` | Requires code; otherwise `NeedsClarification`. |
| `find_customer` | `FindCustomerAgent` | — | Read-only; returns `{reply:, done: true}` after one search. |
| `queue_customer` | `QueueCustomerAgent` | `:enqueue_customer` | Resolves customer + provider (by code or name; ambiguity raises `NeedsClarification`). |
| `walk_in_session` | `WalkInSessionAgent` | `:start_walk_in_session` | Auto-creates the customer if not found (`new: true` in the `@customer` cache). |
| `finish_session` | `FinishSessionAgent` | `:finish_session` | Single state — `done` first turn. |
| `add_order` | `AddOrderAgent` | `:add_order_item` | Resolves catalog item kind. |
| `remove_order` | `RemoveOrderAgent` | `:remove_order_item` | — |
| `issue_invoice` | `IssueInvoiceAgent` | `:issue_invoice` | Calls `Commerce::FinalizeOrderJob#perform` inline (synchronously). |

---

## 5. Sequence diagrams

### 5.1 Single-intent write — "queue Maria with Alice"

```mermaid
sequenceDiagram
    autonumber
    actor Staff
    participant CH as ChatChannel
    participant J as ChatAskJob
    participant R as AI::Router
    participant SS as SessionStore
    participant IC as IntentClassifier (Mistral)
    participant FE as FieldExtractor (Mistral)
    participant QA as QueueCustomerAgent
    participant TX as ToolExecutor
    participant DB as Postgres
    participant BR as Broadcaster
    participant MSG as Assistant::Message

    Staff->>CH: "queue Maria with Alice"
    CH-->>Staff: thinking:true
    CH->>J: perform_later
    J->>R: route(message)
    R->>R: assert_tenant!
    R->>SS: load(chat)
    SS-->>R: {} (idle)
    R->>IC: classify
    IC-->>R: {intent: :queue_customer}
    R->>QA: new({}).advance(message)
    QA->>FE: extract_queue_fields
    FE-->>QA: {customer_name: "Maria", provider_name: "Alice"}
    QA->>DB: Customer.search("Maria")
    DB-->>QA: [Maria Lopez(C-MAR)]
    QA->>DB: Provider.search("Alice")
    DB-->>QA: [Alice Tan]
    QA-->>R: {reply: "Please confirm: Queue Maria Lopez (C-MAR) with Alice Tan. yes/no",<br/>agent_state: {state: :confirming, ...}}
    R->>SS: save(active_agent: :queue_customer, agent_state: …)
    R->>BR: assistant(reply)
    BR->>MSG: chat.add_message(:assistant, reply)
    MSG-->>CH: broadcast_to(account)

    Staff->>CH: "yes"
    CH->>J: perform_later
    J->>R: route("yes")
    R->>SS: load
    SS-->>R: {active_agent: :queue_customer, agent_state: {...}}
    R->>QA: new(agent_state).advance("yes")
    QA->>QA: affirmative?("yes") → true
    QA-->>R: {action: :enqueue_customer, params: {customer:, provider:}, done: true, summary: "Maria Lopez queued with Alice Tan."}
    R->>TX: run(:enqueue_customer, params)
    TX->>DB: Calendar::Event.enqueue!
    DB-->>TX: event
    TX-->>R: Result(ok: true, payload: event)
    R->>SS: clear!(:active_agent)
    R->>BR: assistant(summary)
    BR->>MSG: add_message
    MSG-->>CH: broadcast
```

### 5.2 Mid-flow clarification — ambiguous provider

```mermaid
sequenceDiagram
    autonumber
    actor Staff
    participant R as Router
    participant QA as QueueCustomerAgent
    participant DB as Postgres
    participant SS as SessionStore
    participant BR as Broadcaster

    Staff->>R: "queue Carl with Carman"
    R->>QA: new({}).advance(msg)
    QA->>DB: Customer.search("Carl") → [Carl]
    QA->>DB: Provider.search("Carman") → [Carman A, Carman B]
    QA-->>R: raise NeedsClarification(<br/>  reply: "Multiple providers — which one? 1. Carman A 2. Carman B",<br/>  agent_state: {state: :resolving, ...}<br/>)
    R->>SS: save(active_agent: :queue_customer, agent_state: …)
    R->>BR: assistant(e.reply)

    Staff->>R: "Carman A"
    R->>SS: load → active_agent present
    R->>QA: new(persisted_state).advance("Carman A")
    Note over QA: state still :resolving — re-runs FieldExtractor on the new message
    QA->>DB: Provider.search("Carman A") → [Carman A]
    QA-->>R: {reply: confirmation_summary, agent_state: {state: :confirming, ...}}
```

### 5.3 Multi-intent plan — "create Maria, queue her with Alice"

```mermaid
sequenceDiagram
    autonumber
    actor Staff
    participant R as Router
    participant IC as IntentClassifier
    participant P as Planner
    participant PD as PlannerDecomposer (Mistral)
    participant CA as CreateCustomerAgent
    participant QA as QueueCustomerAgent
    participant TX as ToolExecutor
    participant SS as SessionStore
    participant BR as Broadcaster

    Staff->>R: "create Maria Lopez 0917… then queue with Alice"
    R->>IC: classify
    IC-->>R: {intent: :multi, intents: [:create_customer, :queue_customer]}
    R->>P: plan(message, [...])
    P->>PD: decompose(message, intents)
    PD-->>P: [{agent: :create_customer, params: {full_name: "Maria Lopez", contact_number: "0917…"}},<br/>{agent: :queue_customer, params: {provider_name: "Alice"}}]
    P->>SS: save(active_plan: {tasks:, current: 0, results: [], awaiting_confirm: true})
    P->>BR: assistant("I'll run: 1. Create Maria… 2. Queue with Alice… yes/no")

    Staff->>R: "yes"
    R->>SS: load → active_plan present
    R->>P: resume("yes")
    P->>P: awaiting_confirm + affirmative? → true
    P->>P: execute_next_task (current = 0)
    P->>CA: new.advance_with_params(task[:params])
    CA->>CA: resolve_entities! + state = :confirming
    CA-->>P: {reply: confirmation_summary, agent_state: {state: :confirming, ...}}
    P->>P: pending_confirmation? → auto-advance("yes")
    P->>CA: advance("yes")
    CA-->>P: {action: :create_customer, params:, done: true, summary:}
    P->>TX: run(:create_customer, params) → ok, payload: Customer
    P->>P: thread_context_forward(plan_state, outcome) — injects customer_code into remaining tasks
    P->>SS: save (current = 1)
    P->>P: execute_next_task (current = 1)
    P->>QA: new.advance_with_params({provider_name: "Alice", customer_code: "C-MAR"})
    QA-->>P: {reply: confirm, agent_state: :confirming}
    P->>P: auto-advance("yes")
    P->>QA: advance("yes")
    QA-->>P: {action: :enqueue_customer, params:, done: true, summary:}
    P->>TX: run(:enqueue_customer, …) → ok
    P->>SS: save (current = 2)
    P->>SS: clear!(:active_plan)
    P->>BR: assistant("All tasks completed: 1. … 2. …")
```

### 5.4 Overview — read-only short-circuit

```mermaid
sequenceDiagram
    autonumber
    actor Staff
    participant R as Router
    participant IC as IntentClassifier
    participant OV as Overview
    participant DB as Postgres
    participant LLM as Mistral Small
    participant BR as Broadcaster

    Staff->>R: "how's today going?"
    R->>IC: classify → {intent: :overview}
    R->>OV: report(chat)
    OV->>DB: waiting events + wait times
    OV->>DB: today walk-ins (in_session/occured)
    OV->>DB: new customers today + last 7d avg
    OV->>DB: orders today + revenue cents
    OV->>LLM: NarrativeSchema.ask(SYSTEM_PROMPT + data.to_json)
    alt LLM ok and narrative present
        LLM-->>OV: {narrative: "Today (2026-05-23): …"}
        OV-->>R: narrative string
    else any failure
        OV-->>R: data_fallback(data) — deterministic Ruby template
    end
    R->>BR: assistant(report)
    Note over R: active_agent is NOT touched — a mid-confirmation user<br/>can ask "how's today going?" and still complete their workflow
```

---

## 6. Data flow

### 6.1 Level-0 DFD (context)

```mermaid
flowchart LR
    STAFF((Staff)) -- "messages" --> SYS[[Assistant v2 system]]
    SYS -- "thinking flag,<br/>assistant replies,<br/>hydration broadcasts" --> STAFF
    SYS <-- "AR reads/writes" --> TEN[(Tenant Postgres)]
    SYS <-- "classify / extract / decompose / narrate" --> LLM[(Mistral Small)]
```

### 6.2 Level-1 DFD (assistant subsystem)

```mermaid
flowchart LR
    STAFF((Staff)) -- "ask payload" --> P1((1. Transport<br/>ChatChannel))
    P1 -- "thinking:true" --> STAFF
    P1 -- "account_id, data" --> P2((2. Job runner<br/>ChatAskJob))
    P2 -- "chat" --> P3((3. Router))
    P3 -- "load/save" --> D1[(ai_session JSONB)]

    P3 -- "fresh turn" --> P4((4. IntentClassifier))
    P4 <-- "prompt/completion" --> LLM[(Mistral Small)]
    P4 -- "{intent}" --> P3

    P3 -- ":multi" --> P5((5. Planner))
    P5 -- "decompose" --> P6((6. PlannerDecomposer))
    P6 <-- "prompt/completion" --> LLM
    P5 -- "tasks JSONB" --> D1

    P3 -- "task intent" --> P7((7. AgentClass#advance))
    P7 -- "extract" --> P8((8. FieldExtractor))
    P8 <-- "prompt/completion" --> LLM
    P8 -- "fields hash" --> P7
    P7 -- "AR search" --> TEN[(Tenant DB)]
    P7 -- "NeedsClarification" --> P3

    P3 -- "{action, params}" --> P9((9. ToolExecutor))
    P5 -- "{action, params}" --> P9
    P9 -- "AR write" --> TEN
    P9 -- "SessionOrchestrator / OrderEditor" --> TEN
    P9 -- "Result{ok, payload, error}" --> P3

    P3 -- ":overview" --> P10((10. Overview))
    P10 -- "queries" --> TEN
    P10 <-- "narrate" --> LLM
    P10 -- "narrative or fallback" --> P3

    P3 -- ":out_of_scope" --> P11((11. OutOfScope))

    P3 -- "assistant content" --> P12((12. Broadcaster))
    P5 -- "assistant content" --> P12
    P12 -- "add_message" --> D2[(Assistant::Message)]
    D2 -- "after_commit" --> P1
    P1 -- "broadcast_to account" --> STAFF
```

### 6.3 Persisted entities

```mermaid
erDiagram
    Account ||--o{ AssistantChat : owns
    AssistantChat ||--o{ AssistantMessage : "has many"
    AssistantMessage ||--o{ AssistantToolCall : "has many"
    AssistantAIModel ||--o{ AssistantChat : "used by"
    AssistantAIModel ||--o{ AssistantMessage : "used by"

    AssistantChat {
        bigint id PK
        text agent
        integer status "open|active|closed|error"
        bigint account_id FK
        jsonb ai_session "v2 — state carrier"
        bigint assistant_ai_model_id FK
    }
    AssistantMessage {
        bigint id PK
        bigint assistant_chat_id FK
        bigint account_id FK
        string role
        text content
        json content_raw
        integer input_tokens
        integer output_tokens
        integer cached_tokens
        bigint assistant_tool_call_id FK
    }
    AssistantToolCall {
        bigint id PK
        string tool_call_id UK
        string name
        jsonb arguments
        bigint assistant_message_id FK
    }
    AssistantAIModel {
        bigint id PK
        string model_id
        string provider
        integer context_window
        integer max_output_tokens
        jsonb pricing
    }
```

Note: v2 does **not** use `parent_id` (no sub-agent chats) and does **not** persist an
`ExecutionPlan` table — plans live entirely inside `ai_session` JSONB. The Phase 9 sunset also
drops the `assistant_execution_plans` table (a leftover from v1's plan-execute extension).

---

## 7. `ai_session` — the state carrier

The `assistant_chats.ai_session` JSONB column is the **only** persisted state v2 uses for
conversational continuity. It has exactly three top-level shapes:

```mermaid
stateDiagram-v2
    [*] --> Idle : {}\nfresh chat or just cleared
    Idle --> SingleIntent : NeedsClarification or :confirming\n→ SessionStore.save(active_agent:, agent_state:)
    Idle --> MultiIntent : Planner.plan\n→ SessionStore.save(active_plan: {...})
    SingleIntent --> Idle : action executed OR no-action done\n→ SessionStore.clear!(:active_agent)
    MultiIntent --> Idle : all tasks completed OR cancelled\n→ SessionStore.clear!(:active_plan)
    MultiIntent --> MultiIntent : pause_for_input(active_agent, agent_state)\n— planner pauses on a task's NeedsClarification
```

### 7.1 Shapes

| Shape | When | Keys |
|---|---|---|
| `{}` | Idle | — |
| `{ active_agent: "queue_customer", agent_state: {state: "confirming", collected: {…}, …} }` | Mid single-intent | `active_agent`, `agent_state` |
| `{ active_plan: { tasks: […], current: 0, results: [], awaiting_confirm: true } }` | Mid multi-intent | `active_plan` |
| `{ active_plan: { …, active_agent: "queue_customer", agent_state: {…} } }` | Plan paused on a task's clarification | adds `active_agent` + `agent_state` nested inside `active_plan` |

### 7.2 `SessionStore` invariants

- Reads always `deep_symbolize_keys` — callers get symbol keys.
- Writes always `deep_stringify_keys` — JSONB stores strings.
- `clear!` strips paired keys via `PAIRED_KEYS`:
  - `clear!(chat, :active_agent)` also strips `agent_state`
  - `clear!(chat, :active_plan)` strips just `active_plan` (the plan dictionary already contains
    its inner `active_agent` / `agent_state`)

This is the only writer of `ai_session` — agents, Planner, Router, and ToolExecutor all route
through it. That single seam is what makes the state-carrier auditable.

---

## 8. `NeedsClarification` — the structured ambiguity exception

```ruby
module Assistant
  class NeedsClarification < StandardError
    attr_reader :reply, :agent_state
    def initialize(reply:, agent_state:)
      @reply = reply
      @agent_state = agent_state
      super(reply)
    end
  end
end
```

Why an exception? Because mid-resolution ambiguity (multiple customers match "Carl", provider
not found, service unknown) is naturally a **non-local exit** — the agent's resolution path
cannot return a normal "done" or "ready" shape until it has the missing input. Hoisting it as an
exception lets each agent write resolution as a straight-line procedure that *raises* when stuck,
without every helper threading a "are we still good?" boolean.

### 8.1 Single rescue site

The Router's `run_agent` is the **only** rescue site for `NeedsClarification`:

```ruby
def run_agent(agent_class, user_message, agent:, state: nil)
  result = agent_class.new(state || {}).advance(user_message)
  handle_result(result, agent: agent)
rescue Assistant::NeedsClarification => e
  SessionStore.save(@chat, active_agent: agent, agent_state: e.agent_state)
  Broadcaster.assistant(@chat, e.reply)
end
```

The Planner has its own equivalent rescue (`pause_for_input`) for in-plan clarifications, so it
can transition `active_plan.active_agent = sym` without exiting the plan.

### 8.2 What gets persisted

`e.agent_state` is whatever `agent.serialize` returned at the moment of the raise. On the next
turn, `BaseAgent.new(state).restore(state)` rehydrates the cached `@customer` / `@provider` etc.
The agent re-runs `advance` with the user's clarification message; its `:resolving` branch
re-runs `FieldExtractor`, the resolution methods re-search the DB, and either resolve, raise
again, or transition to `:confirming`.

---

## 9. Planner — multi-intent orchestration

### 9.1 Flow

```mermaid
flowchart TD
    M[multi-intent user message] --> CL[IntentClassifier → :multi, intents]
    CL --> PL1[Planner#plan]
    PL1 --> DEC[PlannerDecomposer.decompose<br/>Mistral structured output]
    DEC --> PL2[normalize_task — keep only TASK_MAP-known intents,<br/>strip empty params]
    PL2 --> PL3[plan_state = {tasks, current: 0, results: [], awaiting_confirm: true}]
    PL3 --> PL4[SessionStore.save active_plan]
    PL4 --> BR1[Broadcaster.assistant plan_summary tasks<br/>"I'll run the following… reply yes to confirm all"]

    BR1 --> WAIT((wait for next user turn))
    WAIT --> RUM[Router → active_plan? → Planner#resume]
    RUM --> CONF{awaiting_confirm?}
    CONF -- yes --> AFF{affirmative?}
    AFF -- no --> CANCEL[SessionStore.clear active_plan,<br/>"Plan cancelled."]
    AFF -- yes --> SET[awaiting_confirm = false] --> EX[execute_next_task]
    CONF -- no --> AA{active_agent in plan?}
    AA -- yes --> DEL[delegate_to_active_task<br/>= agent_class.new state.advance msg]
    AA -- no --> EX

    EX --> ALL{current ≥ tasks.size?}
    ALL -- yes --> DONE[clear active_plan, "All tasks completed: …"]
    ALL -- no --> RUN[agent_class.new.advance_with_params task params]
    RUN -.->|raises| NC2[NeedsClarification → pause_for_input]
    RUN --> CAP{pending_confirmation?}
    CAP -- yes --> AC[auto-advance "yes"<br/>plan-level yes already covered batch]
    CAP -- no --> HR
    AC --> HR[handle_task_result]
    DEL --> HR

    HR --> RE{result.shape}
    RE -- {action, params, done} --> TX[ToolExecutor.run]
    TX --> TC[thread_context_forward — inject customer_code from outcome.payload into remaining tasks]
    TC --> NEXT[current += 1, save, execute_next_task]
    RE -- {reply, done} --> NEXT
    RE -- mid --> PAUSE[pause_for_input]

    PAUSE --> WAIT
    NC2 --> WAIT
    NEXT --> ALL
```

### 9.2 Plan-level vs. task-level confirmation

A single plan-level "yes" replaces all task-level confirmations. The mechanism:

1. `Planner.plan` saves `awaiting_confirm: true` and broadcasts the plan summary.
2. User says "yes" → Planner.resume sees `awaiting_confirm`, validates affirmative, sets
   `awaiting_confirm = false`.
3. For each task: call `agent.advance_with_params(task[:params])` — the base class skips
   `:resolving` and jumps straight to `:confirming`.
4. If the resulting state is `:confirming`, the Planner auto-advances with `"yes"`
   (`pending_confirmation?` check) to short-circuit the agent's confirmation step.
5. The task executes via `ToolExecutor`. `thread_context_forward` copies the resolved
   `customer.code` into all remaining tasks' params so step 2 of "create then queue" doesn't
   re-prompt for the same customer.

### 9.3 Mid-plan clarification

If a task raises `NeedsClarification` (or returns mid-workflow), the Planner calls
`pause_for_input(plan_state, agent_sym, agent_state, reply)`:

- Sets `plan_state[:active_agent] = sym` and `plan_state[:agent_state] = state`
- Saves `active_plan` (NOT `active_agent` at the top level — the agent is *nested* inside the
  plan)
- Broadcasts the reply

The next user turn re-enters the Router, hits the `active_plan` branch first, and the Planner's
`resume` sees both `awaiting_confirm == false` and `plan_state[:active_agent]` present →
`delegate_to_active_task`, which is the planner's mid-flow equivalent of Router's
`resume_active_agent`.

---

## 10. `ToolExecutor` — the deterministic write boundary

```ruby
module Assistant::AI
  class ToolExecutor
    Result = Struct.new(:ok, :payload, :error, keyword_init: true) do
      def ok? = ok == true
    end

    def self.run(action, params = {})
      new.public_send(action, **params.to_h.symbolize_keys)
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => e
      Result.new(ok: false, error: e.message)
    end

    def start_walk_in_session(customer:, provider:, services:) … end
    def create_customer(**attrs)                                  … end
    def find_customer(query:)                                     … end
    def update_customer(code:, **attrs)                           … end
    def add_order_item(order:, catalog_item:, quantity: 1)        … end
    def remove_order_item(order_item:)                            … end
    def issue_invoice(order:)                                     … end
    def enqueue_customer(customer:, provider:)                    … end
    def finish_session(event:)                                    … end
  end
end
```

### 10.1 Invariants

- **No LLM.** ToolExecutor never calls a model. It's a fixed dispatch table.
- **One public method per action.** The agent emits `{action: :enqueue_customer, params: …}`;
  the executor responds to that symbol via `public_send`. Adding a new action means adding a new
  public method here, not changing the dispatcher.
- **AR errors are caught at the boundary.** Only `RecordInvalid` and `RecordNotFound` are caught
  — everything else bubbles to GoodJob (which retries via `BaseJob`).
- **Pure-Ruby helpers under the hood.** `start_walk_in_session` delegates to
  `SessionOrchestrator.start!`; line items delegate to `OrderEditor`. Those helpers wrap their
  own AR transactions and are independently callable from controllers or the console.

### 10.2 Action → side effect map

| Action | DB writes | Other side effects |
|---|---|---|
| `start_walk_in_session` | `Calendar::Event` (enqueue + start), `Commerce::Order` (draft → pending → confirmed → in_progress), `Commerce::OrderItem×N` | One transaction. |
| `create_customer` | `Customer::Record` | Activity logging by model. |
| `find_customer` | — (read) | — |
| `update_customer` | `Customer::Record` | — |
| `add_order_item` | `Commerce::OrderItem` insert | — |
| `remove_order_item` | `Commerce::OrderItem` delete | — |
| `issue_invoice` | Whatever `Commerce::FinalizeOrderJob#perform` writes (invoked *synchronously*, in-job) | Notable — not enqueued. |
| `enqueue_customer` | `Calendar::Event` | — |
| `finish_session` | `Calendar::Event` (`:occured`), order checkout via `Calendar::CheckoutOrderJob#perform` (synchronous) | — |

---

## 11. `Overview` — read-only daily snapshot

`Overview.report(chat)` is the only intent that bypasses both the agent layer and the
SessionStore. It runs four ActiveRecord queries, optionally narrates them via Mistral Small, and
falls back to a deterministic Ruby template on any LLM failure.

### 11.1 Data block shape

```ruby
{
  date: "2026-05-23",
  waiting: {
    count: 3,
    longest_wait_minutes: 22,
    customers: [{code:, name:, waiting_for_minutes:}, …]
  },
  walk_ins_today: 7,
  new_customers: { today: 4, last_7_days_avg: 2.7 },
  orders: { today_count: 9, by_status: { in_progress: 3, draft: 1, … }, total_revenue_cents: 4_250_000 }
}
```

### 11.2 Narration pipeline

```mermaid
flowchart TD
    A[Overview.report] --> B[collect_data — 4 AR queries]
    B --> C[Mistral Small + NarrativeSchema<br/>SYSTEM_PROMPT: verbatim numbers, no markdown,<br/>flag wait > 20m, ±50% new customers vs avg, etc.]
    C --> D{LLM ok + narrative present?}
    D -- yes --> E[return narrative]
    D -- no, parse error, or empty --> F[data_fallback: deterministic Ruby template<br/>"Today (2026-05-23): • Waiting: 3 (longest 22m) …"]
    E --> G[Broadcaster.assistant report]
    F --> G
```

### 11.3 Why Overview does not clear `active_agent`

A user might be mid-confirmation on a queue task and ask "how's today going?" — the read-only
overview is harmless and should not interrupt the workflow. The Router calls
`Broadcaster.assistant(Overview.report(chat))` and returns; `active_agent` survives. The next
turn resumes the queue agent exactly where it paused.

---

## 12. Broadcasting & transport

### 12.1 Single seam

```ruby
module Assistant::AI::Broadcaster
  def self.assistant(chat, content)
    chat.add_message(role: :assistant, content: content)
  end
end
```

That's the entire module. Every user-visible assistant turn — from Router, Planner, ToolExecutor
result, ad-hoc clarification — flows through this one method. `Assistant::Message#after_commit
:broadcast_to_account` then fans out to ActionCable. See ADR 0011 for the broadcasting
invariant.

### 12.2 ChatChannel

```ruby
class Assistant::ChatChannel < ApplicationCable::Channel
  def subscribed
    stream_for current_account
    stream_for current_tenant
    SendAvailableProductsServicesJob.perform_later
    SendAvailableProvidersJob.perform_later
    SendCustomersTodayJob.perform_later
    SendOrdersTodayJob.perform_later
  end

  def ask(data)
    broadcast_to(current_account, { thinking: true })
    ChatAskJob.perform_later(current_account.id, data)
  end
end
```

Two streams:

| Stream | Audience | Payloads |
|---|---|---|
| `current_account` | logged-in user | `thinking`, `reply` |
| `current_tenant` | all users of the org | `providers`, `catalog_services`, `customers`, `orders` |

### 12.3 Hydration jobs

Same five Send*Job classes as v1 (subscribed-time context hydration). They are queue-shared with
inference (`:assistant`), so subscription bursts contend with classifier/extractor calls. No
queue separation in v2.

---

## 13. State machines

### 13.1 `Assistant::Chat#status`

```mermaid
stateDiagram-v2
    [*] --> open : Chat.find_or_create_by!
    open --> closed : status_closed!\n(ChatAskJob idle > 1h)
    open --> error : ChatAskJob rescues RubyLLM::BadRequestError
    closed --> [*]
    error --> [*]
```

Same as v1 — `active` enum value remains dead.

### 13.2 Agent state machine (canonical)

```mermaid
stateDiagram-v2
    [*] --> resolving
    resolving --> resolving : NeedsClarification\n(persisted, broadcast)
    resolving --> confirming : entities resolved\n→ confirmation_summary
    confirming --> done : affirmative? + action emitted\n→ ToolExecutor
    confirming --> resolving : negative?\n"what should I change?"
    confirming --> confirming : neither\n"reply yes or no"
    done --> [*]
```

### 13.3 Plan state machine (`active_plan`)

```mermaid
stateDiagram-v2
    [*] --> awaiting_confirm : Planner#plan
    awaiting_confirm --> running : affirmative?
    awaiting_confirm --> cancelled : not affirmative?
    running --> running : task completes → current++ → execute_next_task
    running --> paused : task raises NeedsClarification\nOR returns mid-workflow
    paused --> running : delegate_to_active_task succeeds
    running --> completed : current ≥ tasks.size
    completed --> [*]
    cancelled --> [*]
```

---

## 14. The LLM seams (and only the seams)

v2's design discipline is that LLMs are called only at these four points:

| # | Seam | When | Provider | Schema |
|---|---|---|---|---|
| 1 | `IntentClassifier.classify` | Fresh turn (no active agent / plan) | Mistral Small | Raw JSON (`{intent}` or `{intent: multi, intents}`) |
| 2 | `FieldExtractor.extract_*` | Inside an agent's `:resolving` branch | Mistral Small | One `RubyLLM::Schema` per intent (9 schemas) |
| 3 | `PlannerDecomposer.decompose` | `:multi` classification | Mistral Small | `PlanSchema` (array of `TaskItemSchema`) |
| 4 | `Overview.narrate` | `:overview` short-circuit | Mistral Small | `NarrativeSchema` (`narrative: string`) |

Everything else — routing, confirmation matching, state machine transitions, entity resolution,
SQL writes, broadcasting — is deterministic Ruby. The LLM cannot **decide** to write anything;
it can only **classify** and **extract**.

### 14.1 FieldExtractor robustness

```ruby
def llm_chat(schema:, ask:)
  raw = RubyLLM.chat
    .with_instructions(schema::SYSTEM_PROMPT)
    .with_schema(schema)
    .ask(ask)
    .content

  data = raw.is_a?(String) ? JSON.parse(raw) : raw
  data.transform_keys(&:to_sym)
rescue JSON::ParserError
  {}
end
```

- Tolerates Hash *or* JSON string (different providers return different shapes).
- Parser failure → empty hash, not a crash. The agent's resolution methods then raise
  `NeedsClarification` for the missing fields.

### 14.2 IntentClassifier robustness

- Strips Markdown code fences (`FENCE_RE`) before parsing — Mistral Small sometimes wraps JSON in
  ```` ```json ... ``` ````.
- Validates intent symbol against `INTENTS` whitelist; unknown intents collapse to
  `:out_of_scope`.
- For `:multi`, intersects with `INTENTS` and drops `:out_of_scope` — a multi-intent message
  cannot include a refused intent.

---

## 15. Tenant isolation

```ruby
def assert_tenant!
  expected = @chat.account&.current_tenant&.tenant_name
  return if expected.nil?  # tests without organization / tenant_name
  return if Apartment::Tenant.current == expected
  raise "Tenant mismatch: expected #{expected}, got #{Apartment::Tenant.current}"
end
```

The Router asserts the Apartment schema *before* any other work. If the worker landed in the
wrong tenant (public schema, or another tenant), the assertion raises and the job fails fast
rather than reading or writing the wrong organisation's data. This is a v2 hardening over v1,
which relied entirely on middleware-set `Current.organization`.

---

## 16. Comparison with v1 and v3

| Aspect | v1 | v2 | v3 |
|---|---|---|---|
| Orchestration | LLM (`ChatAI`) picks sub-agent tool | LLM **only** classifies + extracts; Router dispatches by symbol | LLM `CategoryClassifier` → `DispatchAgent` (planner) → `ActorAgent` (executor) |
| Confirmation | Sub-agent prompt + sticky routing | **Regex** `BaseAgent.affirmative?` | Anchored-regex `ConfirmGate` + `prior_status` invariant |
| Multi-intent | Orchestrator chains, or `PlannerTool` | `Planner` + `PlannerDecomposer`; single batch confirm; `thread_context_forward` | DispatchAgent multi-turn |
| State carrier | `Chat#parent_id` + nested chats | `assistant_chats.ai_session` JSONB | DispatchAgent child chat + `ai_session.category` |
| Writes gated by | Sub-agent "done = final" contract | Agent emits `{action:, params:}`; **ToolExecutor** is the only writer | Allowed-write set: `named ∩ category ∩ gate` |
| Ambiguity | Sub-agent emits `need feedback` | `NeedsClarification` exception, single rescue site | DispatchAgent JSON `confirmation` / `pending` |
| LLM models | Mistral Small + Medium | Mistral Small (one provider) | Mistral Small + DeepSeek v4 Pro |
| LLM seams | Every turn for every agent + sub-agent | 1 classify + 1 extract + (optional) 1 narrate per turn | 1 classify + 1 dispatch + 1 actor per turn |
| Loop-prevention | `handle_terminal_halt`, sticky route, STOP rules | Regex gate + bounded state machine | Iteration cap + dispatch-child closure |
| Read snapshots | Calendar sub-agent (LLM) | `Overview` (no agent, no session) | DispatchAgent read tools |

### 16.1 Why v2 was retired

ADR 0013 documents the move from v2 to v3. The dominant motivations:

1. **Per-intent agents proliferate**. Nine agents, nine schemas, nine resolution paths — every
   new operation needed a new agent class plus a schema. The dispatch/actor split in v3 replaces
   nine classes with two LLM agents + a tool whitelist.
2. **PlannerDecomposer's task params are a parallel extraction pipeline**. v2 has both
   `FieldExtractor` (per-agent) and `PlannerDecomposer` (cross-agent), each with their own
   schema set. Two extraction layers means two prompts to maintain, two sources of drift.
3. **No prior-turn invariant on writes**. v2's regex gate confirms *this turn* but does not
   require the prior turn to have been an explicit confirmation message. v3 ties the two
   together: writes are allowed iff prior status was `confirmation` AND current gate is open.
4. **Read snapshots and reads-in-general are split unevenly**. `Overview` is one-off; everything
   else routes through an agent. v3 centralises reads on the DispatchAgent.

---

## 17. Phase 9 sunset (what's removed on master)

`docs/superpowers/plans/2026-05-16-care-connect-v2-phase-9-sunset.md` describes the master-side
removal:

- `ChatAskJob` flipped to call `AI::Router.new(chat).route(message)` only (v1 code path removed
  on the v2 branch, removed from master in the sunset commit).
- Feature flag `care_connect_v2_enabled` deleted.
- `assistant_execution_plans` table dropped (v1 plan-execute feature).
- v1 production code + specs deleted.
- ADR 0013 added as the historical record.

The v2 branch is **preserved** as the source-of-truth for the design captured here. Anyone
adopting v3 should read this doc to understand the deterministic-pipeline philosophy that v2
crystallised — v3 keeps the same philosophy but inverts the LLM layout (two narrow LLM
agents framing a deterministic gate, vs. v2's deterministic frame around a single classify +
extract LLM call).

---

## 18. References

- v2 branch: `hook-care-connect-v2-agent`
- Long-form companion (on v2 branch): `app/domains/assistant/ARCHITECTURE.md`
- Design spec: `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md`
- Daily-overview spec: `docs/superpowers/specs/2026-05-17-care-connect-v2-daily-overview-design.md`
- Foundation plans:
  `docs/superpowers/plans/2026-05-{08,11,12}-care-connect-v2-*.md`
- Daily Overview plan: `docs/superpowers/plans/2026-05-17-care-connect-v2-daily-overview.md`
- Phase 9 sunset plan: `docs/superpowers/plans/2026-05-16-care-connect-v2-phase-9-sunset.md`
- ADR 0011 — broadcast on `add_message` (inject-then-halt origin)
- ADR 0013 — task-scoped agent architecture (v2 retirement record)
- Predecessor design: [`architecture_v1.md`](architecture_v1.md)
- Successor design: [`architecture_v3.md`](architecture_v3.md)
