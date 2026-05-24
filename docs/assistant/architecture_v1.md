# Assistant v1 — Architecture & Data-Flow Specification

> Status: **Active** (branch `master`)
> Source-of-truth code: `app/domains/assistant/`
> Companion: [`app/domains/assistant/ARCHITECTURE.md`](../../app/domains/assistant/ARCHITECTURE.md) (long-form reference)
> Related ADRs: 0011 (inject-then-halt), 0013 (v2 retirement), 0014 (v3 planner/executor split)
> Successor: [`architecture_v3.md`](architecture_v3.md) — DispatchAgent + ActorAgent split (on branch `care-connect-v3-agent`)

---

## 1. Purpose

Assistant v1 is the AI chat layer for Care Connect — a salon / barbershop / spa staff operations
assistant. It receives natural-language messages from staff (e.g. *"queue John"*, *"start session
for Maria with Alice for a haircut"*, *"how's today going?"*) and turns them into:

- **Reads**: customer / provider lookups, waiting list, in-session list, today's bookings/orders
- **Writes**: customer create/update, provider create/update, queue addition, session start, session
  finish

v1's defining shape is a **supervisory orchestrator + domain sub-agents** topology. A single LLM
(`Assistant::ChatAI`, Mistral Small) classifies every staff turn, then *calls a sub-agent as a
tool*. The sub-agent runs its own LLM loop against domain-specific tools, returns a structured
`SubAgentResponse`, and the orchestrator forwards the result verbatim to the user.

v1 is what ships on `master` today. It is preserved here for reference; v3 (orchestrator +
planner/executor split with regex-guarded confirmation gate) is the in-progress successor.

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
        PEX[Assistant::PlanExecutorJob]
        SAP[SendAvailableProvidersJob]
        SPS[SendAvailableProductsServicesJob]
        SCT[SendCustomersTodayJob]
        SOT[SendOrdersTodayJob]
    end

    subgraph Domain["app/domains/assistant"]
        subgraph Orchestrator
            CAI[Assistant::ChatAI<br/>RubyLLM::Agent]
            CBA[Assistant::ChatBaseAgent]
            BT[Assistant::BaseTool]
        end

        subgraph SubAgentTools
            CST[ConversationalSubAgentTool]
            CUT[Customer::SubAgentTool]
            PRT[Provider::SubAgentTool]
            CLT[Calendar::SubAgentTool]
            COT[Commerce::SubAgentTool]
            PLT[Assistant::PlannerTool]
            RPT[Assistant::RetryPlanTool]
        end

        subgraph SubAgents
            CA[ConversationalAgent<br/>mistral-medium-2505]
            CU[Customer::ChatAgent<br/>mistral-small-latest]
            PR[Provider::ChatAgent<br/>mistral-small-latest]
            CL[Calendar::ChatAgent<br/>mistral-small-latest]
            CO[Commerce::ChatAgent<br/>mistral-small-latest]
        end

        subgraph PlanExec["Plan-Execute (added Apr 2026)"]
            PB[Assistant::PlanBuilder]
            PE[Assistant::PlanExecutor]
            PS[Assistant::PlanSchema]
        end

        subgraph Models
            CHAT[(Assistant::Chat)]
            MSG[(Assistant::Message)]
            TC[(Assistant::ToolCall)]
            EP[(Assistant::ExecutionPlan)]
            AIM[(Assistant::AIModel)]
        end
    end

    subgraph DomainTools["Domain-side tools"]
        CTU[Customer Find/Create/Update]
        PTU[Provider Find/Create/Update]
        CLTU[Waiting/InSession/Queue/Start/Finish]
        COTU[Commerce tools]
    end

    subgraph DB["(Postgres / Tenant schema)"]
        CR["(Customer::Record)"]
        PP["(Provider::Profile)"]
        EV["(Calendar::Event)"]
        ORD["(Commerce::Order)"]
    end

    subgraph LLM
        MISTRAL["Mistral provider<br/>small / medium"]
        DEEPSEEK["DeepSeek<br/>optional via ENV"]
    end

    UI -- ask(payload) --> CH
    CH -- perform_later --> ASK
    CH -- on subscribe --> SAP
    CH -- on subscribe --> SPS
    CH -- on subscribe --> SCT
    CH -- on subscribe --> SOT

    ASK -- ChatAI.find_or_create_by! --> CAI

    CAI -.->|structured output| MISTRAL
    CA -.-> MISTRAL
    CU -.-> MISTRAL
    PR -.-> MISTRAL
    CL -.-> MISTRAL
    CO -.-> MISTRAL

    CAI --> CST --> CA
    CAI --> CUT --> CU
    CAI --> PRT --> PR
    CAI --> CLT --> CL
    CAI --> COT --> CO
    CAI --> PLT
    CAI --> RPT

    PLT --> PB
    PLT -- enqueue --> PEX
    PEX --> PE
    PE --> CUT
    PE --> PRT
    PE --> CLT
    PE --> COT
    PE --> CST
    PE --> EP

    CU --> CTU --> CR
    PR --> PTU --> PP
    CL --> CLTU --> EV
    CO --> COTU --> ORD

    CAI --> CHAT
    CAI --> MSG
    MSG -- after_commit --> CH
    CH -- broadcast_to(account) --> UI
    SAP --> CH
    SPS --> CH
    SCT --> CH
    SOT --> CH
```

### 2.2 Module responsibilities

| Module | Type | Responsibility |
|---|---|---|
| `Assistant::ChatChannel` | ActionCable channel | Authenticated WebSocket; receives `ask(data)`, enqueues `ChatAskJob`, hydrates client context on subscribe by firing four "Send…" jobs. |
| `Assistant::ChatAskJob` | GoodJob | Loads `Account`, sets `Current.*`, idles-expires the orchestrator chat after 1h, calls `chatai.ask(message)`. |
| `Assistant::ChatBaseAgent` | Class (`RubyLLM::Agent`) | Shared base. `chat_model Chat`, `temperature 0`, ENV-driven provider switch, `TOON_PROMPT` injection, `find_or_create_by!` lifecycle. |
| `Assistant::ChatAI` | Agent (LLM, orchestrator) | Single supervisory agent. Classifies the staff message, routes to **one** sub-agent tool per turn, copies its response verbatim. |
| `Assistant::BaseTool` | Class (`RubyLLM::Tool`) | Shared base for sub-agent tools. Holds `SubAgentResponse` schema, `sub_agent` factory, `reset_sub_agent!`, and the **inject-then-halt** safety helper. |
| `Assistant::ConversationalAgent` | Agent (LLM) | Greetings, smalltalk, capability explanations. Mistral Medium, temperature 0.5. No tools. Monthly rotating personality. |
| `Customer::ChatAgent` | Agent (LLM) | Tools: Find, Create, Update on `Customer::Record`. |
| `Provider::ChatAgent` | Agent (LLM) | Tools: Find, Create, Update on `Provider::Profile`. |
| `Calendar::ChatAgent` | Agent (LLM) | Tools: WaitingList, InSessionList, Queue, StartSession, FinishSession. |
| `Commerce::ChatAgent` | Agent (LLM) | Order / order-line tooling (terminal step in any plan). |
| `Assistant::PlannerTool` | `BaseTool` | Calls `PlanBuilder` to produce a multi-step `ExecutionPlan`, enqueues `PlanExecutorJob`, returns a status message. |
| `Assistant::PlanBuilder` | Service (LLM) | One-shot Mistral call that produces a validated `ExecutionPlan` (`steps` JSONB, domain whitelist, commerce-terminal rule). |
| `Assistant::PlanExecutor` | Service | Dependency-aware traversal of `next_runnable_steps`, dispatches each step to the matching `SubAgentTool`, broadcasts progress, synthesises a final summary. |
| `Assistant::RetryPlanTool` | `BaseTool` | Resumes or cancels a paused `ExecutionPlan`. |
| `Assistant::Chat` | AR | Conversation node — orchestrator chats are roots, sub-agent chats are children via `parent_id`. Sliding-window + summary compaction infrastructure. |
| `Assistant::Message` | AR | Single turn. `after_commit` broadcast to the account stream for parent-chat assistant + user messages. |
| `Assistant::ToolCall` | AR | Wraps `ruby_llm`'s tool-call records. |
| `Assistant::ExecutionPlan` | AR | Multi-step plan with `steps` JSONB, dependency edges, and `pending → running → completed/failed/paused` status. |
| `Assistant::AIModel` | AR | Provider/model metadata catalogue. |
| `Send*Job` | GoodJob | Context-hydration jobs broadcast on `ChatChannel#subscribed`: providers, services, customers, orders. |

### 2.3 Source layout

```
app/domains/assistant/
├── ai_agents/assistant/
│   ├── chat_base_agent.rb            # RubyLLM::Agent base + TOON prompt
│   ├── base_tool.rb                  # RubyLLM::Tool base + SubAgentResponse + handle_terminal_halt
│   ├── chat_ai.rb                    # Supervisory orchestrator
│   ├── chat_ai/
│   │   ├── response.rb               # Orchestrator structured-output schema
│   │   ├── tools.rb                  # `tools do … end` registration block
│   │   └── transient_instructions.rb # Dynamic prompt fragments per turn
│   ├── conversational_agent.rb       # Greetings/smalltalk sub-agent
│   ├── conversational_agent/
│   │   ├── personality.rb            # AGENT_PERSONALITIES[month]
│   │   └── tools.rb                  # (placeholder — no tools yet)
│   ├── conversational_sub_agent_tool.rb  # ChatAI-side tool wrapping ConversationalAgent
│   ├── plan_schema.rb                # LLM structured-output schema
│   ├── plan_builder.rb               # Plan synthesis (one-shot LLM)
│   ├── planner_tool.rb               # ChatAI-side tool: build + enqueue plan
│   ├── retry_plan_tool.rb            # ChatAI-side tool: resume/cancel
│   ├── plan_executor.rb              # Step traversal + broadcast
│   ├── domain_centroids.rb           # Embedding centroids (intent assist)
│   ├── intent_classifier.rb          # Per-domain classifier
│   ├── intent_router.rb              # Centroid-based routing helper
│   ├── needs_clarification.rb        # Clarification heuristic
│   └── ai/                           # Internal helpers (router, planner_decomposer, etc.)
├── channels/assistant/chat_channel.rb
├── jobs/assistant/
│   ├── base_job.rb
│   ├── chat_ask_job.rb
│   ├── plan_executor_job.rb
│   ├── message_load_job.rb           # TODO: remove
│   ├── send_available_products_services_job.rb
│   ├── send_available_providers_job.rb
│   ├── send_bookings_today_job.rb    # WIP / broken
│   ├── send_customers_today_job.rb
│   └── send_orders_today_job.rb
└── models/assistant/
    ├── chat.rb
    ├── message.rb
    ├── tool_call.rb
    ├── ai_model.rb
    ├── execution_plan.rb
    └── transient_system_message.rb
```

---

## 3. Turn pipeline (the main flow)

Every staff message flows through this pipeline. The orchestrator (`ChatAI`) makes one LLM call,
which may invoke one sub-agent tool, which makes its own LLM loop, returns, and the orchestrator
emits a single structured response.

### 3.1 Pipeline flowchart

```mermaid
flowchart TD
    A[Staff types message in React UI] --> B[ChatChannel#ask data]
    B --> B1[broadcast_to account: thinking=true]
    B --> C[ChatAskJob.perform_later account_id, data]

    C --> D[ChatAskJob#perform]
    D --> D1[Current.account = Account.find]
    D1 --> D2[Current.organization = Organization.current]
    D2 --> E{ChatAI chat idle > 1h?}
    E -- yes --> E1[status_closed! prior chat]
    E -- no --> F
    E1 --> F[ChatAI.find_or_create_by! account:, parent: nil]

    F --> G[ChatAI#ask message]
    G --> G1[Mistral Small structured output<br/>schema: ChatAI::Response]

    G1 --> H{Tool call emitted?}
    H -- no --> H1[ChatAI returns clarification<br/>or out-of-scope answer]
    H -- yes --> I[BaseTool#execute query:, query_state:]

    I --> I1{query_state == initialise?}
    I1 -- yes --> I2[reset_sub_agent! — close prior child chat]
    I1 -- no --> J
    I2 --> J[SubAgent.find_or_create_by!<br/>parent: orchestrator chat, account:]

    J --> K[SubAgent#ask query]
    K --> K1[Mistral Small structured output<br/>schema: SubAgentResponse]
    K1 --> L{Sub-agent emits tool call?}
    L -- yes --> L1[Domain tool execute<br/>DB read/write + activity]
    L1 --> K1
    L -- no --> M[SubAgent emits final SubAgentResponse<br/>status: idle/need feedback/<br/>waiting confirmation/unfulfilled/done]

    M --> N[handle_terminal_halt parsed]
    N --> N1{status ∈ done/unfulfilled/idle?}
    N1 -- yes --> N2[@chat.add_message<br/>role: :assistant, content: parsed.message,<br/>content_raw: parsed]
    N2 --> N3[halt content — stop ChatAI tool loop]
    N1 -- no --> N4[return content<br/>ChatAI may call another tool<br/>e.g. multi-step queue-by-name]

    N3 --> O
    N4 --> G1
    H1 --> O[ChatAI emits final structured response<br/>via Message after_commit]
    O --> P[ChatChannel.broadcast_to account, { reply: … }]
    P --> Q[Browser renders assistant message<br/>+ TOON data via React UI]
```

### 3.2 Pipeline step reference

| # | Step | Code reference | Effect |
|---|---|---|---|
| 0 | Client subscribes | `ChatChannel#subscribed` | Streams `current_account` and `current_tenant`; fires 4 hydration jobs. |
| 1 | Staff sends | `ChatChannel#ask(data)` | Broadcasts `thinking: true`, enqueues `ChatAskJob`. |
| 2 | Job picks up | `ChatAskJob#perform` | Sets `Current.account` / `Current.organization`. Idle-expires the orchestrator chat if > 1h. |
| 3 | Resolve orchestrator chat | `ChatAI.find_or_create_by!` | One `status_open` chat per (`agent`, `account`, `parent=nil`). Reuse or create. |
| 4 | Orchestrator inference | `chatai.ask(message)` | Mistral Small call. Returns either a clarification (no tool call) or invokes exactly one sub-agent tool. |
| 5 | Tool dispatch | `BaseTool#execute(query, query_state)` | The orchestrator's tool selection is the routing decision. `query_state` is the explicit lifecycle signal. |
| 6 | Reset if initialise | `reset_sub_agent!` | Closes the prior sub-agent chat so the new task starts fresh. |
| 7 | Sub-agent chat | `SubAgent.find_or_create_by!(parent:)` | One `status_open` chat per (agent class, account, parent). |
| 8 | Sub-agent inference | `sub_agent.ask(query)` | Sub-agent runs its own tool loop until it emits a `SubAgentResponse`. |
| 9 | Terminal handling | `handle_terminal_halt(response)` | If `status ∈ {done, unfulfilled, idle}`, inject a parent-chat assistant message and `halt`. Else return the JSON so the orchestrator can chain another sub-agent (multi-step). |
| 10 | Broadcast | `Message#broadcast_to_account` | `after_commit` callback streams the assistant turn back over ActionCable. |

### 3.3 Routing rules (orchestrator prompt)

Evaluated in strict order inside `ChatAI`'s system prompt:

1. **Sticky routing** — if the previous tool call returned `need feedback` or `waiting
   confirmation`, forward the next user message to the **same** sub-agent (without reclassifying).
2. **Multi-step chain** — if a Customer/Provider sub-agent returned `done` with a record code, and a
   Calendar action is still pending, immediately call the Calendar sub-agent with the resolved
   code.
3. **One-shot classify** — otherwise, classify the request and call exactly one sub-agent.
4. **Ambiguous** — if the orchestrator cannot decide, it replies asking for clarification (the only
   path that emits a final response without a tool call).
5. **Multi-domain planning (RULE 0)** — if the request requires 3+ independent operations across
   different domains, call `planner` instead of routing turn-by-turn.
6. **Paused-plan resumption (RULE 0b)** — `retry / continue / resume / cancel` while a plan is
   paused calls `retry_plan`.

---

## 4. Sequence diagrams

### 4.1 Single-domain read — "find customer John"

```mermaid
sequenceDiagram
    autonumber
    actor Staff
    participant UI as React UI
    participant CH as ChatChannel
    participant J as ChatAskJob
    participant O as ChatAI (Mistral S)
    participant CT as Customer::SubAgentTool
    participant CA as Customer::ChatAgent
    participant FT as Customer::ChatAgent::Tools::Find
    participant DB as Postgres

    Staff->>UI: "find customer John"
    UI->>CH: ask({message})
    CH-->>UI: thinking:true
    CH->>J: perform_later
    J->>O: chatai.ask("find customer John")
    O->>CT: execute(query: "Find John", query_state: "initialise")
    CT->>CA: find_or_create_by!(parent: chatai_chat)
    CT->>CA: ask("Find John")
    CA->>FT: find(name: "John")
    FT->>DB: pgvector + ILIKE hybrid search
    DB-->>FT: [Customer::Record(code: "CZ78J")]
    FT-->>CA: toon-encoded result
    CA-->>CT: SubAgentResponse{status: "done", data.toon, type: "customer"}
    CT->>O: handle_terminal_halt → @chat.add_message + halt(json)
    O-->>CH: ChatAI emits final response (verbatim message + toon)
    CH-->>UI: broadcast reply
```

### 4.2 Multi-step write — "queue John"

Two sub-agents in one turn. Customer resolves, then Calendar queues.

```mermaid
sequenceDiagram
    autonumber
    actor Staff
    participant UI as React UI
    participant CH as ChatChannel
    participant J as ChatAskJob
    participant O as ChatAI
    participant CT as Customer::SubAgentTool
    participant CA as Customer::ChatAgent
    participant CFT as Customer Find
    participant CL as Calendar::SubAgentTool
    participant CG as Calendar::ChatAgent
    participant QT as Calendar Queue tool
    participant SCJ as SendCustomersTodayJob
    participant DB as Postgres

    Staff->>UI: "queue John"
    UI->>CH: ask
    CH->>J: perform_later
    J->>O: chatai.ask("queue John")
    Note over O: rule 3 — classify → Customer first
    O->>CT: execute("Find John. If not found, create.", initialise)
    CT->>CA: ask
    CA->>CFT: find(name: "John")
    CFT->>DB: search
    DB-->>CFT: Customer(CZ78J)
    CFT-->>CA: toon
    CA-->>CT: {status: "done", code: "CZ78J"}
    CT->>O: return JSON (NOT halted — intermediate tool)
    Note over O: rule 2 — done + code + Calendar pending → chain
    O->>CL: execute("queue CZ78J", initialise)
    CL->>CG: ask("queue CZ78J")
    CG->>QT: queue(customer_code: "CZ78J")
    QT->>DB: Calendar::Event upcoming
    QT->>DB: PublicActivity :queue
    QT->>SCJ: perform_later
    QT-->>CG: toon(event)
    CG-->>CL: {status: "done", data.toon, type: "queue"}
    CL->>O: handle_terminal_halt → halt
    O-->>CH: final response broadcast
```

### 4.3 Confirmation flow — "queue Maria" (not found)

```mermaid
sequenceDiagram
    autonumber
    actor Staff
    participant O as ChatAI
    participant CT as Customer::SubAgentTool
    participant CA as Customer::ChatAgent
    participant CH as ChatChannel

    Staff->>O: "queue Maria"
    O->>CT: execute("Find Maria. If not found, create.", initialise)
    CT->>CA: ask
    CA-->>CT: {status: "need feedback", message: "Confirm full name and phone?"}
    CT->>O: return JSON (NOT halted — need feedback)
    O-->>CH: emit clarification verbatim

    Staff->>O: "Maria Lopez, 0917…"
    Note over O: rule 1 — sticky route to Customer
    O->>CT: execute(prior reply, "reply")
    CT->>CA: ask (same chat, NOT reset)
    CA-->>CT: {status: "waiting confirmation", message: "Create Maria Lopez? yes/no"}
    CT->>O: return JSON

    Staff->>O: "yes"
    O->>CT: execute("yes", "reply")
    CT->>CA: ask
    CA->>CA: Create.execute(name: "Maria Lopez", phone: "0917…")
    CA-->>CT: {status: "done", code: "CGABC", toon}
    CT->>O: handle_terminal_halt → halt
    O-->>CH: emit done + chain Calendar (rule 2)
```

### 4.4 Multi-domain plan — "set up Maria as customer, queue her with Alice, start session"

```mermaid
sequenceDiagram
    autonumber
    actor Staff
    participant O as ChatAI
    participant PT as PlannerTool
    participant PB as PlanBuilder
    participant EP as ExecutionPlan
    participant PEJ as PlanExecutorJob
    participant PE as PlanExecutor
    participant CT as Customer::SubAgentTool
    participant CL as Calendar::SubAgentTool
    participant CH as ChatChannel

    Staff->>O: long multi-step request
    Note over O: rule 0 (RULE 0) — 3+ ops across domains
    O->>PT: planner.execute(message)
    PT->>PB: build(message)
    PB->>PB: Mistral Small + PlanSchema → steps[]
    PB->>EP: ExecutionPlan.create!(steps, status: pending)
    EP-->>PB: id
    PT->>PEJ: perform_later(plan_id)
    PT->>O: halt({status: "done", message: "Plan started…"})
    O-->>CH: broadcast confirmation

    PEJ->>PE: run(plan_id)
    PE->>PE: tenant guard (Apartment.current ↔ org tenant)
    PE->>EP: status_running!
    loop until all_completed? or first failure
        PE->>EP: next_runnable_steps
        EP-->>PE: [{id, domain, query, deps}]
        alt domain = "customer"
            PE->>CT: execute(query, initialise)
            CT-->>PE: SubAgentResponse
        else domain = "calendar"
            PE->>CL: execute(query, initialise)
            CL-->>PE: SubAgentResponse
        end
        PE->>EP: mark_step!(id, status:, result:)
        PE->>CH: broadcast step_progress
    end
    alt all_completed?
        PE->>PE: synthesize_and_broadcast
        PE->>EP: status_completed!
        PE->>CH: broadcast final summary
    else any failure
        PE->>EP: status_paused!
        PE->>CH: broadcast paused + retry instruction
    end
```

---

## 5. Data flow

### 5.1 Level-0 DFD (context)

```mermaid
flowchart LR
    STAFF((Staff user)) -- "natural-language<br/>messages" --> SYS[[Assistant v1 system]]
    SYS -- "thinking flag,<br/>assistant replies,<br/>TOON payloads" --> STAFF
    SYS <-- "tenant data<br/>customers / providers /<br/>events / orders" --> TENANT[(Tenant Postgres schema)]
    SYS <-- "prompt + completion" --> LLM[(LLM provider —<br/>Mistral or DeepSeek)]
    SYS -- "context hydration<br/>broadcasts" --> STAFF
```

### 5.2 Level-1 DFD (assistant subsystem)

```mermaid
flowchart LR
    STAFF((Staff)) -- "ask payload" --> P1((1. Transport<br/>ChatChannel))
    P1 -- "thinking:true" --> STAFF
    P1 -- "account_id, data" --> P2((2. Job runner<br/>ChatAskJob))
    P2 -- "Current.* set" --> P3((3. Orchestrator<br/>ChatAI))
    P3 <-- "prompt / completion" --> LLM[(LLM provider)]
    P3 -- "tool_call query, query_state" --> P4((4. SubAgentTool))
    P4 -- "find_or_create_by! parent: orch_chat" --> D1[(Assistant::Chat store)]
    P4 -- "ask(query)" --> P5((5. Sub-agent<br/>domain LLM loop))
    P5 <-- "prompt / completion" --> LLM
    P5 -- "domain tool call" --> P6((6. Domain tools<br/>Find/Create/Update/<br/>Queue/Start/Finish))
    P6 <-- "read/write" --> TEN[(Tenant schema:<br/>customers, providers,<br/>events, orders)]
    P6 -- "PublicActivity records" --> D2[(activities)]
    P6 -- "enqueue context refresh" --> P7((7. Send*Job<br/>broadcasters))
    P5 -- "SubAgentResponse<br/>{status, message, data.toon}" --> P4
    P4 -- "@chat.add_message<br/>halt(json)" --> D1
    D1 -- "after_commit" --> P1
    P1 -- "reply broadcast" --> STAFF
    P7 -- "providers / customers /<br/>services / orders" --> P1
```

### 5.3 Persisted entities

```mermaid
erDiagram
    Account ||--o{ AssistantChat : owns
    AssistantChat ||--o{ AssistantChat : "parent_id"
    AssistantChat ||--o{ AssistantMessage : "has many"
    AssistantMessage ||--o{ AssistantToolCall : "has many"
    AssistantAIModel ||--o{ AssistantChat : "model used"
    AssistantAIModel ||--o{ AssistantMessage : "model used"
    AssistantChat ||--o{ AssistantExecutionPlan : "owns plan"
    Account ||--o{ AssistantExecutionPlan : "owns plan"

    AssistantChat {
        bigint id PK
        text agent
        integer status "open|active|closed|error"
        bigint account_id FK
        bigint parent_id FK "self-ref: orchestrator → sub"
        bigint assistant_ai_model_id FK
    }
    AssistantMessage {
        bigint id PK
        bigint assistant_chat_id FK
        bigint account_id FK
        string role "user|assistant|tool|system|app|summary"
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
        text thought_signature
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
    AssistantExecutionPlan {
        bigint id PK
        bigint chat_id FK
        bigint account_id "no FK across schemas"
        integer status "pending|running|paused|completed|failed"
        jsonb steps
    }
```

`steps` JSONB element shape:

```json
{
  "id": "step_1",
  "domain": "customer",
  "intent": "create patient",
  "query": "Create patient Maria Lopez",
  "dependencies": ["step_0"],
  "status": "pending",
  "result": null,
  "error": null
}
```

---

## 6. State machines

### 6.1 `Assistant::Chat` status

```mermaid
stateDiagram-v2
    [*] --> open : Chat.create (find_or_create_by!)
    open --> closed : status_closed!\n(reset_sub_agent!, idle 1h, terminal halt for sub-chats)
    open --> error : ChatAskJob rescues RubyLLM::BadRequestError
    closed --> [*]
    error --> [*]

    note right of open
        Reused across turns by
        (agent, account, parent) tuple
    end note
    note right of closed
        Sub-agent reset on
        query_state: initialise
        OR 1-hour orchestrator idle
    end note
```

`active(1)` is defined in the enum but no code sets it — currently dead.

### 6.2 `Assistant::ExecutionPlan` status

```mermaid
stateDiagram-v2
    [*] --> pending : ExecutionPlan.create
    pending --> running : PlanExecutor#run
    running --> completed : all_completed?
    running --> failed : non-recoverable error
    running --> paused : step failure
    paused --> pending : RetryPlanTool "retry"
    paused --> failed : RetryPlanTool "cancel"
    completed --> [*]
    failed --> [*]
```

### 6.3 Sub-agent `SubAgentResponse.status` lifecycle

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> need_feedback : ambiguous user input
    need_feedback --> waiting_confirmation : user supplied missing info
    waiting_confirmation --> done : "yes" → tool executes
    waiting_confirmation --> unfulfilled : "no" / refusal
    idle --> done : tool succeeded one-shot
    idle --> unfulfilled : refusal-without-tools
    need_feedback --> unfulfilled : user gives up
    done --> [*]
    unfulfilled --> [*]
```

`done`, `unfulfilled`, and `idle` are **terminal** — `handle_terminal_halt` injects an assistant
message and calls `halt`, preventing further tool calls in the orchestrator's loop.

---

## 7. Safety, loop prevention, and invariants

v1 has no regex-based confirmation gate (that is v3's contribution). It relies on five
overlapping mechanisms, each enforced in a different layer:

### 7.1 Mechanisms

| # | Mechanism | Layer | Location | What it prevents |
|---|---|---|---|---|
| 1 | `done`/`unfulfilled`/`idle` are final | Sub-agent prompt | `BaseTool::SUBAGENT_PROMPT` lines 17–18 | Sub-agent re-entering its own tools after a terminal status |
| 2 | Inject-then-halt | Sub-agent tool wrapper | `BaseTool#handle_terminal_halt` | Mistral Small emitting a schema response **and** a new tool call in one forward pass → infinite re-entry (see [ADR 0011](../adr/0011-inject-then-halt.md)) |
| 3 | Refusal-without-tools | Per-agent prompt | Customer / Provider / Calendar / Commerce agents | A misrouted request from triggering tool calls that fail and spin |
| 4 | Calendar STOP rule | Calendar agent prompt | "Set status to 'done' and STOP — do NOT call any further tools" | Multi-tool overview summarisation looping into "verification" |
| 5 | Sticky routing + reset on initialise | Orchestrator prompt + `reset_sub_agent!` | `ChatAI` prompt rule 1, `BaseTool#reset_sub_agent!` | Misclassification mid-workflow; state leaking across requests |

### 7.2 The two re-entry failure modes inject-then-halt closes

1. **Infinite tool loop** — Mistral Small's structured-output forward pass can emit *both* a final
   schema response **and** a new tool call in the same generation. `ruby_llm`'s
   `handle_tool_calls` then calls `complete` again, re-entering the same `SubAgentTool`. Returning
   a plain string never breaks the loop. `halt()` (returning `RubyLLM::Tool::Halt`) does.

2. **Silent halt** — `halt(content)` saves the content as a `:tool` message, not `:assistant`. The
   broadcast `after_commit` on `Message` only fires for `:assistant` parent-chat messages, so the
   user sees nothing. The pattern is therefore:

   ```ruby
   @chat.add_message(role: :assistant, content: parsed["message"], content_raw: parsed)
   halt(content)
   ```

   First inject the visible message, then halt the tool loop.

### 7.3 Where the pattern applies

- **Always halt:** terminal sub-agents — Calendar, Commerce, Conversational, Planner, RetryPlan
- **Never halt (return JSON):** intermediate sub-agents — Customer, Provider — because the
  orchestrator chains them into a follow-up Calendar call in the queue-by-name workflow
- **Status canonicalisation:** `BaseTool::STATUS_ALIASES` maps `fulfilled / success / completed →
  done` to absorb provider-specific drift from DeepSeek and Mistral Small

---

## 8. Sub-agents — capability matrix

| Sub-agent | File | Model | Temperature | Tools | Refusal pattern |
|---|---|---|---|---|---|
| `ConversationalAgent` | `assistant/conversational_agent.rb` | `mistral-medium-2505` | 0.5 | (none — see TODO) | "Do NOT attempt domain actions" → `idle` |
| `Customer::ChatAgent` | `customer/chat_agent.rb` | `mistral-small-latest` | 0 | Find / Create / Update | "respond with `unfulfilled` IMMEDIATELY — do NOT call any tools" |
| `Provider::ChatAgent` | `provider/chat_agent.rb` | `mistral-small-latest` | 0 | Find / Create / Update | Same pattern |
| `Calendar::ChatAgent` | `calendar/chat_agent.rb` | `mistral-small-latest` | 0 | WaitingList / InSessionList / Queue / StartSession / FinishSession | "respond with `unfulfilled` and do NOT call any tools" |
| `Commerce::ChatAgent` | `commerce/chat_agent.rb` | `mistral-small-latest` | 0 | Order-side tools (terminal) | Refusal-without-tools |

### 8.1 Tool inventory

| Sub-agent | Tool | Required params | Side effect |
|---|---|---|---|
| Customer | `Find` | none (all optional) | Hybrid pgvector + ILIKE on `Customer::Record` |
| Customer | `Create` | `name` | `Customer::Record.create!`, `create_activity(:create)` |
| Customer | `Update` | (code + fields) | Update record by code |
| Provider | `Find` / `Create` / `Update` | structurally identical to Customer | |
| Calendar | `WaitingList` | none | `status_upcoming` events for today grouped by owner |
| Calendar | `InSessionList` | none | `status_in_session` events for today |
| Calendar | `Queue` | `customer_code` | `owner.events.queue.for(customer)` → upcoming event + `:queue` activity + `SendCustomersTodayJob` |
| Calendar | `StartSession` | `queue_id`, `professional_service` | Transition `:in_session`, set `starts_at`, assign provider, fire `CreateOrderJob` |
| Calendar | `FinishSession` | `queue_id` | Transition `:occured`, set `ends_at`, fire `CheckoutOrderJob` |
| Commerce | (order / line-item tools) | varies | Terminal — no further chaining |

### 8.2 Code-format vocabulary baked into the orchestrator prompt

| Code | Prefix | Example |
|---|---|---|
| Provider | `P` | `P5MX8` |
| Customer | `C` | `CZ78J` |
| Queue (event) | alphanumeric | `WW9iE` |

The orchestrator uses these prefixes to disambiguate which sub-agent owns which entity in
multi-step chains (rule 2 of §3.3).

### 8.3 ConversationalAgent — monthly personality rotation

The system prompt is built inside an `instructions do … end` block (a `Proc`), evaluated on every
`find_or_create_by!`. `Time.current.month` therefore re-resolves per request — `AGENT_PERSONALITIES`
flips at month boundaries without a restart.

| Month | Persona | MBTI |
|---|---|---|
| 1 | The Stoic Life Coach | ENTJ |
| 2 | The Hopeless Romantic | INFP |
| 3 | The Restless Explorer | ENTP |
| 4 | The Witty Trickster | ESTP |
| 5 | The Nurturing Gardener | ISFJ |
| 6 | The Laid-back Optimist | ESFP |
| 7 | The Bold Adventurer | ESTJ |
| 8 | The Nostalgic Dreamer | INFJ |
| 9 | The Sharp Academic | INTJ |
| 10 | The Mysterious Sage | INTP |
| 11 | The Grateful Storyteller | ENFJ |
| 12 | The Generous Celebrant | ENFP |

**Nuance:** `BaseTool#sub_agent` memoises `@sub_agent` per `BaseTool` instance. Because `ChatAI`'s
`tools do … end` block re-instantiates tools on each `apply_configuration` (i.e. per request),
memoisation never spans a month boundary in practice.

---

## 9. Plan-Execute multi-agent orchestration

Added April 2026 to support requests that span 3+ sub-agents or require conditional sequences
beyond the queue-by-name workflow. Plans run **outside** the request cycle and broadcast progress
back over ActionCable.

### 9.1 Components

| Module | Type | Responsibility |
|---|---|---|
| `Assistant::PlanSchema` | `RubyLLM::Schema` | Structured output schema for plan generation. |
| `Assistant::PlanBuilder` | Service (LLM) | One-shot Mistral Small call producing a validated `ExecutionPlan`. Enforces `VALID_DOMAINS` and the commerce-terminal rule. |
| `Assistant::PlannerTool` | `BaseTool` | Registered first in `ChatAI`. Builds the plan, enqueues `PlanExecutorJob`, injects a confirmation message, halts. |
| `Assistant::PlanExecutorJob` | `BaseJob` | Loads the plan, calls `PlanExecutor#run`. |
| `Assistant::PlanExecutor` | Service | Step traversal, dispatch via `DOMAIN_TOOL_MAP`, per-step progress broadcasts, final synthesis. |
| `Assistant::RetryPlanTool` | `BaseTool` | Resumes paused plans (resets failed steps to pending, re-enqueues) or cancels them. |

### 9.2 `DOMAIN_TOOL_MAP`

```ruby
{
  "customer"       => Customer::SubAgentTool,
  "provider"       => Provider::SubAgentTool,
  "calendar"       => Calendar::SubAgentTool,
  "commerce"       => Commerce::SubAgentTool,
  "conversational" => ConversationalSubAgentTool
}
```

Each tool is invoked with `execute(query: step["query"], query_state: "initialise")` — every plan
step starts a fresh sub-agent chat to avoid context bleed.

### 9.3 Step state diagram

```mermaid
stateDiagram-v2
    [*] --> pending
    pending --> running : next_runnable_steps picked it up
    running --> completed : sub-agent returned :done
    running --> failed : sub-agent returned :unfulfilled or raised
    failed --> pending : RetryPlanTool "retry"
    completed --> [*]
```

### 9.4 Broadcast envelope (per step)

```ruby
ChatChannel.broadcast_to(
  account,
  {
    thinking: false,
    step_progress: { step_id:, domain:, intent:, status:, message: }
  }
)
```

### 9.5 Validation rules

- All step `domain` values must be in `VALID_DOMAINS` (`customer`, `provider`, `calendar`,
  `commerce`, `conversational`).
- Commerce steps are **terminal** — no other step may declare a dependency on a commerce step.
  Violations raise `PlanBuilder::CommerceTerminalViolation`.

---

## 10. Background jobs

All jobs inherit from `Assistant::BaseJob`:

- Queue: `:assistant`
- Retries `RubyLLM::BadRequestError` up to 3× with polynomial backoff
- Delegates `broadcast_to` to `ChatChannel`

| Job | Trigger | Responsibility |
|---|---|---|
| `ChatAskJob` | `ChatChannel#ask` | Resolve `ChatAI` (with 1h idle expiry), run inference, mark `status_error!` on `BadRequestError`. |
| `PlanExecutorJob` | `PlannerTool` / `RetryPlanTool` | Run `PlanExecutor#run` for a given plan id. |
| `SendAvailableProvidersJob` | `ChatChannel#subscribed`, Calendar tools | Broadcast today's available providers + their in-progress events. |
| `SendAvailableProductsServicesJob` | `ChatChannel#subscribed` | Broadcast catalog services/products. **Bug:** both blocks query `Catalog::Service.available`; products payload is wrong. |
| `SendCustomersTodayJob` | `ChatChannel#subscribed`, Calendar tools | Broadcast today's booked customers (optional `filter_customer_ids`). |
| `SendOrdersTodayJob` | `ChatChannel#subscribed` | Broadcast today's orders with customer + attendant. |
| `SendBookingsTodayJob` | WIP | **Broken** — calls `account.current_tenant`, which does not exist. |
| `MessageLoadJob` | Deprecated | TODO: remove. References `account.messages` which may not exist. |

Queue contention warning: all hydration jobs run on `:assistant`, so they compete with inference
jobs whenever a tab is opened. On a busy floor with many concurrent subscriptions, expect inference
latency to spike at subscribe time.

---

## 11. ActionCable transport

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

Two stream targets:

| Stream | Audience | Payloads |
|---|---|---|
| `current_account` | Logged-in user | `thinking`, `reply`, `step_progress` |
| `current_tenant` | All users of the org | `providers`, `catalog_services`, `customers`, `orders` |

---

## 12. TOON — Token-Oriented Object Notation

TOON is an indentation-based encoding embedded in every agent's system prompt via
`ChatBaseAgent::TOON_PROMPT`. It carries structured data through the conversation chain with
40–70% fewer tokens than JSON.

**Format rules:**

1. `key: value` — scalar field
2. `key:` alone — nested object (children indented 2 spaces)
3. `key[N]: v1,v2,...` — primitive array
4. `key[N]{col1,col2,...}:` — tabular array
5. `- value` / `- key: value` — mixed array items

**Critical invariant:** the orchestrator must pass `data.toon` through **verbatim**. The React UI
interprets dates and codes inside TOON payloads, so any reformatting by the orchestrator breaks
rendering. The orchestrator prompt has explicit instructions to copy `status`, `message`, and
`data.toon` byte-for-byte from the sub-agent response.

**Example — today's queue:**

```
events[3]{id,customer.code,customer.name,status}:
  1,C-ABC,Juan Cruz,queued
  2,C-DEF,Maria Lopez,in_session
  3,C-GHI,Pedro Reyes,done
```

---

## 13. Conventions and patterns

### 13.1 `query_state` — explicit lifecycle signal

Every `SubAgentTool` exposes a `query_state` parameter. The orchestrator sets it deterministically:

| Value | Meaning | Effect |
|---|---|---|
| `initialise` | Start of a new task | Calls `reset_sub_agent!` (close prior child chat) |
| `instruction` | New instruction in an ongoing task | Reuses the open sub-agent chat |
| `reply` | User reply to a sub-agent prompt | Reuses the open sub-agent chat |

This is the v1 equivalent of v3's `ConfirmGate` — but here the orchestrator infers the state from
prompt rules rather than from regex on the user's text.

### 13.2 Tenant isolation

- Tools use `Organization.current.events`, `Organization.current.customers`, etc.
- `ChatAskJob` sets `Current.account` and `Current.organization` but **does not call
  `organization.switch!`** — it relies on middleware that may not be invoked in worker contexts.
- See gotcha 13 below.

### 13.3 Activity logging

| Action | Activity key | Owner | Recipient |
|---|---|---|---|
| Queue customer | `:queue` / `:re_assigned` | `@chat.account` | provider |
| Start session | `:session_started` | `@chat.account` | event |
| Finish session | `:session_ended` | `@chat.account` | event |
| Create customer | `:create` | `@chat.account` | customer |

### 13.4 `halt` vs raw return inside sub-agent tools

| Tool | Returns | Why |
|---|---|---|
| `ConversationalSubAgentTool` | `halt(response.content.to_json)` | Terminal — never chains |
| `Customer::SubAgentTool` | raw `response.content.to_json` (no halt) | May chain into Calendar |
| `Provider::SubAgentTool` | raw `response.content.to_json` (no halt) | May chain into Calendar |
| `Calendar::SubAgentTool` | raw → wrapped by `handle_terminal_halt` | Terminal when status is done/unfulfilled/idle |
| `Commerce::SubAgentTool` | `handle_terminal_halt` | Terminal by plan rule |

A previously inconsistent direct-return path in Calendar was unified under
`handle_terminal_halt`, which both injects the assistant message **and** halts.

---

## 14. Known gotchas (lifted from `ARCHITECTURE.md`)

1. **`mistral-small-latest` loop risk** on complex Calendar workflows — the `done = final`
   constraint may be ignored. `mistral-medium-2505` / `mistral-large-latest` are commented-out
   escape hatches in `ChatBaseAgent`.
2. **Sub-agent chats are NOT scoped to a user session** — `find_or_create_by!` only matches
   `(agent, account, parent)`. State leaks across abandoned workflows unless `query_state:
   initialise` is sent. The orchestrator must send `initialise` on the first call of each new
   request.
3. **Personality memoisation** is request-scoped — see §8.3.
4. **No orders sub-agent surfaced for direct manipulation** — `Commerce::SubAgentTool` exists for
   plans but the orchestrator does not route order edits directly. `SendOrdersTodayJob` provides
   read-only context.
5. **`SendAvailableProductsServicesJob` bug** — both `catalog_services` and `catalog_products`
   query `Catalog::Service.available`. Products payload is duplicated services.
6. **`SendBookingsTodayJob` is broken** — calls `account.current_tenant` (not a method on
   `Account`). Will raise `NoMethodError` if invoked.
7. **`MessageLoadJob` is deprecated** — references `account.messages` which may not exist.
8. **`ChatAskJob` tenant context** — sets `Current.organization` but does not
   `organization.switch!`. Tenant schema depends on middleware. In some worker configurations the
   public schema is active and tenant queries return nothing or wrong data.
9. **Context compaction not wired** — `Chat#compact!` / `Chat#compact_needed?` exist but nothing
   calls them. At 100+ messages per chat, context balloons until latency degrades. Infrastructure
   built but unused.
10. **`active(1)` enum state is dead** — defined on `Chat` but no transition sets it.
11. **`halt` inconsistency across `SubAgentTool` classes** — see §13.4. Functionally equivalent
    today, but visually divergent and should be aligned.
12. **`extract_content` workaround** on `Assistant::Message` — schema responses are stored as Hash
    in `content_raw`. When replaying history to Mistral, the override serialises back to JSON
    because the provider expects a string.
13. **`PlanExecutor` cross-schema FK** — the migration drops the `account_id` FK on
    `assistant_execution_plans` (`account` lives in the public schema; the plan lives in the tenant
    schema). The column is still present but referential integrity is enforced at the application
    layer.

---

## 15. Comparison with successors

| Aspect | v1 (`master`) | v2 (retired, `hook-care-connect-v2-agent`) | v3 (`care-connect-v3-agent`) |
|---|---|---|---|
| Routing | LLM orchestrator picks sub-agent tool | One fat agent per intent, state-machine pipeline | LLM `CategoryClassifier` → `DispatchAgent` (planner) → `ActorAgent` (executor) |
| Confirmation | Sub-agent prompt + sticky routing | Built into state machine | Anchored-regex `ConfirmGate` + `prior_status` invariant |
| Multi-step | Orchestrator chains tool calls (rule 2) or `PlannerTool` | State machine transitions | Dispatch child chat with iteration cap |
| Tool whitelist | Per sub-agent | Per agent | Computed per-turn: `named ∩ category ∩ gate` |
| LLMs | Mistral Small + Medium | Mistral Small | Mistral Small (classify + actor) + DeepSeek v4 Pro (dispatch) |
| Determinism floor | Sticky routing rule + `handle_terminal_halt` | State machine | Regex gate + transaction-wrapped pipeline |
| Safety invariant | "done = final" sub-agent contract | Implicit in state machine | Writes require **prior turn = confirmation** and current gate = open |

ADRs 0013 (v2 retirement) and 0014 (v3 split) document the motivation for moving away from v1.
The dominant v1 failure modes that v3 addresses:

- Mistral Small ignoring the `done = final` constraint and looping.
- The orchestrator silently re-classifying mid-workflow when the sticky-route prompt was not
  honoured.
- Writes executing on ambiguous "yes" without an explicit confirmation step.

---

## 16. References

- Long-form companion: [`app/domains/assistant/ARCHITECTURE.md`](../../app/domains/assistant/ARCHITECTURE.md)
- ADR 0011 — Inject-then-halt pattern (`doc/adr/0011-…`)
- ADR 0013 — v2 retirement
- ADR 0014 — v3 planner/executor split
- Successor design: [`architecture_v3.md`](architecture_v3.md)
- Source root: `app/domains/assistant/`
- Tests: `spec/domains/assistant/`, `spec/ai_agents/assistant/`
