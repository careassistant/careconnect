# Assistant Domain — Technical Documentation

> Generated: 2026-04-05

---

## Overview

The `assistant` domain is the AI orchestration layer for CareConnect. It provides:

- A **supervisory ChatAI agent** that receives all user messages and routes them to the correct domain sub-agent via tool calls.
- Four **sub-agents** (Conversational, Provider, Customer, Calendar), each responsible for a single domain.
- An **ActionCable channel** (`ChatChannel`) that connects the browser to the job queue.
- A **background job** (`ChatAskJob`) that runs every inference turn on the `:assistant` queue.
- **Persistence models** (`Chat`, `Message`, `ToolCall`, `AIModel`) that store the full conversation graph, including parent/child relationships between the orchestrator and sub-agent chats.
- A **context compaction** mechanism on `Chat` that summarises old messages to avoid hitting the model's context window.

All agents share a common base (`ChatBaseAgent` / `BaseTool`) that enforces tenant isolation, structured output via `SubAgentResponse`, and the TOON data format.

---

## Agent Hierarchy

```
Browser
  |
  | WebSocket (ActionCable)
  v
ChatChannel#ask
  |
  | perform_later
  v
ChatAskJob
  |
  | ChatAI.find_or_create_by!
  v
Assistant::ChatAI  (orchestrator — mistral-small-latest)
  |
  |-- ConversationalSubAgentTool ──> Assistant::ConversationalAgent  (mistral-medium-2505)
  |
  |-- Provider::SubAgentTool ──────> Provider::ChatAgent             (mistral-small-latest)
  |                                    tools: Find, Create, Update
  |
  |-- Customer::SubAgentTool ──────> Customer::ChatAgent             (mistral-small-latest)
  |                                    tools: Find, Create, Update
  |
  |-- Calendar::SubAgentTool ──────> Calendar::ChatAgent             (mistral-small-latest)
                                       tools: WaitingList, InSessionList,
                                              Queue, StartSession, FinishSession
```

Each sub-agent tool creates or re-uses an `Assistant::Chat` record that is a **child** of the orchestrator's `Chat` (`parent_id` FK). Sub-agent conversations are isolated from the orchestrator's message stream but share the same `account_id`.

---

## ChatAI — Orchestrator

**File:** `app/domains/assistant/ai_agents/assistant/chat_ai.rb`

**Model:** `mistral-small-latest` (via `apply_env_llm_provider`)

**Structured output schema — `ChatAI::Response`:**

| Field | Type | Description |
|---|---|---|
| `status` | string | `idle`, `need feedback`, `waiting confirmation`, `unfulfilled`, `done` |
| `message` | string | Conversational reply |
| `data.type` | string (optional) | Record type: `customer`, `provider`, `event`, `queue` |
| `data.toon` | string (optional) | TOON-encoded payload (verbatim from sub-agent) |

**Routing rules (evaluated in strict order):**

1. If the last tool call returned `need feedback` or `waiting confirmation` → forward the user's exact message to that **same** sub-agent. Do not reclassify.
2. If a Customer/Provider sub-agent returned `done` with a code **and** a Calendar action is pending → immediately call Calendar with the resolved code.
3. Otherwise → classify the request and call the correct sub-agent once.
4. If ambiguous → ask the user. This is the only permitted case where the orchestrator responds without a tool call.

**CRITICAL RULES embedded in the prompt:**
- One sub-agent call per turn unless a multi-step workflow is in progress.
- Never fabricate user input.
- Copy sub-agent `status`, `message`, and `data.toon` **verbatim** into the response — no rephrasing, no date reformatting.
- When the Calendar sub-agent returns `done`, the workflow is **finished**. Stop.

**Multi-step workflows:**

| Workflow | Steps |
|---|---|
| Queue by name (customer not in history) | 1. Find/create customer (Customer sub-agent, `query_state: initialise`) → 2. Queue by code (Calendar sub-agent) |
| Queue new customer explicitly | 1. Create customer directly without search (Customer sub-agent) → 2. Queue by code (Calendar sub-agent) |
| Start session by name | Direct to Calendar sub-agent; Calendar resolves the waiting list internally |
| Finish session by name | Direct to Calendar sub-agent; Calendar resolves the in-session list internally |

**Code format knowledge baked into the prompt:**

| Code | Prefix | Example |
|---|---|---|
| Provider code | `P` | `P5MX8` |
| Customer code | `C` | `CZ78J` |
| Queue ref (queue_id) | alphanumeric | `WW9iE` |

---

## ChatBaseAgent

**File:** `app/domains/assistant/ai_agents/assistant/chat_base_agent.rb`

All agents inherit from `Assistant::ChatBaseAgent < RubyLLM::Agent`.

**Key class-level configuration:**

| Setting | Value |
|---|---|
| `chat_model` | `Assistant::Chat` (persists conversation to DB) |
| `temperature` | `0` (overridable per agent) |
| Default model | Resolved via `apply_env_llm_provider` |

**`apply_env_llm_provider`** reads `ENV["LLM_PROVIDER"]`:

| Value | Model used |
|---|---|
| `MISTRAL` (default) | `mistral` provider, caller-specified model name |
| `DEEPSEEK` | `deepseek-reasoner`, forces `response_format: json_object` |

Each agent calls this with its own model override:
- `ChatAI` → `mistral-small-latest`
- `ConversationalAgent` → `mistral-medium-2505`
- All domain agents (Customer, Provider, Calendar) → `mistral-small-latest`

**`find_or_create_by!`** — the chat lifecycle method:

```ruby
# Called by tools to obtain or resume a sub-agent session
def find_or_create_by!(account: nil, parent: nil, **kwargs)
  resolve_chat_record(account:, parent:) do |record|
    input_values, = partition_inputs(kwargs)
    apply_configuration(record, input_values:, persist_instructions: false)
    record
  end
end

def resolve_chat_record(account:, parent:)
  record = Chat.status_open.recent.find_by(agent: name, account:, parent:)
  yield(record.presence || create_agent(account:, parent:))
end
```

This means: **one open chat per agent class per account per parent**. If an open chat exists for `Customer::ChatAgent` with this `account` and `parent`, it is reused. If not, a new one is created. This is tenant-safe because `account` scopes to the current user, and the tenant schema provides DB-level isolation.

**`TOON_PROMPT`** — embedded as a class constant, injected into every agent's instructions via `#{TOON_PROMPT}`. Defines the TOON format (see §TOON Format below).

---

## BaseTool

**File:** `app/domains/assistant/ai_agents/assistant/base_tool.rb`

All sub-agent tools inherit from `Assistant::BaseTool < RubyLLM::Tool`.

**Constants:**

| Constant | Value | Purpose |
|---|---|---|
| `Provider::ChatAgent::Tools::Find::PROVIDER_FIND_LIMIT` | `20` | Max provider records per Find result; Customer Find has its own `Customer::RESULT_LIMIT`. |

**`with_params cache_control: { type: 'ephemeral' }`** — enables prompt caching on the tool definition across providers that support it.

**`SubAgentResponse` schema** — the structured output contract that every sub-agent must conform to:

```ruby
class SubAgentResponse < RubyLLM::Schema
  string :status  # idle | need feedback | waiting confirmation | unfulfilled | done
  string :message
  object :data, required: false do
    string :type   # customer | provider | event | queue
    string :toon   # TOON-encoded payload
  end
end
```

**`sub_agent` — lazy initialisation with appended instructions:**

```ruby
def sub_agent
  @sub_agent ||= find_sub_agent do |agent|
    agent.with_schema(SubAgentResponse)
    agent.with_instructions(<<~PROMPT, replace: true)
      #{agent.agent_instructions}
      When a tool returns data, include it in your message without rephrasing.

      Always report the status of your task in every response:
      - "idle" — no task is in progress.
      - "need feedback" — you need more information from the user.
      - "waiting confirmation" — all data collected, asking user to confirm (yes/no).
      - "done" — task completed. Include the data returned by tools.

      CRITICAL: When your status is "done" or "unfulfilled", your response is final.
      Do NOT make any further tool calls after setting either of these statuses.
    PROMPT
  end
end
```

The `replace: true` flag replaces the entire system prompt with the combined original + appended instructions. The `done`/`unfulfilled` = final rule is the primary loop-prevention mechanism.

**`reset_sub_agent!`** — closes the sub-agent's chat and clears the memoised instance:

```ruby
def reset_sub_agent!
  return if @sub_agent.blank?
  @sub_agent.status_closed!
  @sub_agent = nil
end
```

Called when `query_state == "initialise"` — every new top-level request resets the sub-agent, preventing stale conversation state from leaking across turns.

---

## ConversationalAgent

**File:** `app/domains/assistant/ai_agents/assistant/conversational_agent.rb`

**Model:** `mistral-medium-2505` (higher quality for open-ended conversation)  
**Temperature:** `0.5` (intentionally higher for personality variance)

**Capabilities (used as the tool description):**
- Greet the user and introduce capabilities
- Respond to casual conversation (thanks, how are you, etc.)
- Answer general questions about what the assistant can do

**Monthly personality system — `AGENT_PERSONALITIES`:**

The agent's instructions are defined via `instructions do ... end` (a block, not a string constant). The block is stored as a `Proc` at class definition time and evaluated via `runtime.instance_exec(&block)` inside `apply_configuration`, which is called every time `find_or_create_by!` runs. This means `Time.current.month` resolves at request time, not class load time — the personality rotates without a restart.

```ruby
instructions do
  personality = AGENT_PERSONALITIES[Time.current.month]
  # builds the full prompt string using personality attributes
end
```

**Memoization nuance:** within a single `BaseTool` instance, `@sub_agent ||= find_sub_agent` memoizes the resolved sub-agent. If the same `BaseTool` instance were reused across turns, the personality would be frozen to whichever month it was first resolved. In practice this does not occur: `tools do ... end` in `ChatAI` creates a new `BaseTool` instance on every `apply_configuration` call (i.e., per request), so memoization never spans a month boundary.

Each month maps to a personality with: `name`, `mbti`, `zodiac`, `holidays`, `holiday_influence`, `tone`.

| Month | Personality name | MBTI |
|---|---|---|
| 1 (January) | The Stoic Life Coach | ENTJ |
| 2 (February) | The Hopeless Romantic | INFP |
| 3 (March) | The Restless Explorer | ENTP |
| 4 (April) | The Witty Trickster | ESTP |
| 5 (May) | The Nurturing Gardener | ISFJ |
| 6 (June) | The Laid-back Optimist | ESFP |
| 7 (July) | The Bold Adventurer | ESTJ |
| 8 (August) | The Nostalgic Dreamer | INFJ |
| 9 (September) | The Sharp Academic | INTJ |
| 10 (October) | The Mysterious Sage | INTP |
| 11 (November) | The Grateful Storyteller | ENFJ |
| 12 (December) | The Generous Celebrant | ENFP |

**Hard constraints on the conversational agent:**
- Must NOT perform domain actions (no record searches, no queuing).
- If a domain action is requested, set status to `idle` and suggest what the user can ask.
- Never acknowledge that the personality changes monthly.

**TODO (line 15):** Tools to send summary of customers, providers, bookings, and orders — not yet implemented.

---

## Sub-Agent Capabilities

| Sub-agent | File | Model | Tools | Refusal guard |
|---|---|---|---|---|
| `ConversationalAgent` | `assistant/conversational_agent.rb` | `mistral-medium-2505` | None (no tools) | "Do NOT attempt domain actions" → `status: idle` |
| `Customer::ChatAgent` | `customer/chat_agent.rb` | `mistral-small-latest` | Find, Create, Update | "respond with `unfulfilled` IMMEDIATELY — do NOT call any tools" |
| `Provider::ChatAgent` | `provider/chat_agent.rb` | `mistral-small-latest` | Find, Create, Update | Same pattern as Customer |
| `Calendar::ChatAgent` | `calendar/chat_agent.rb` | `mistral-small-latest` | WaitingList, InSessionList, Queue, StartSession, FinishSession | "respond with `unfulfilled` and do NOT call any tools" |

### Customer::ChatAgent tools

| Tool | File | Required params | What it does |
|---|---|---|---|
| `Find` | `customer/chat_agent/tools/find.rb` | none (all optional) | Hybrid search (pgvector + SQL) across name, email, phone, address, code, date ranges. Defaults to today's created records if no criteria given. |
| `Create` | `customer/chat_agent/tools/create.rb` | `name` | Creates `Customer::Record`, calls `create_activity(:create)` |
| `Update` | `customer/chat_agent/tools/update.rb` | _(not read — not in manifest)_ | Updates existing record by code |

### Provider::ChatAgent tools

Structurally identical to Customer tools. Find/Create/Update on `Provider::Profile`.

### Calendar::ChatAgent tools

| Tool | File | Required params | What it does |
|---|---|---|---|
| `WaitingList` | `calendar/chat_agent/tools/waiting_list.rb` | none | Returns `status_upcoming` events for today, grouped by owner (provider) via `queue_owners_list` |
| `InSessionList` | `calendar/chat_agent/tools/in_session_list.rb` | none | Returns `status_in_session` events for today via `queue_list` |
| `Queue` | `calendar/chat_agent/tools/queue.rb` | `customer_code` | Finds/creates a `Calendar::Event` via `owner.events.queue.for(customer)`. Broadcasts to `SendCustomersTodayJob`. |
| `StartSession` | `calendar/chat_agent/tools/start_session.rb` | `queue_id`, `professional_service` | Transitions event to `in_session`, sets `starts_at`, assigns provider, triggers `CreateOrderJob` |
| `FinishSession` | `calendar/chat_agent/tools/finish_session.rb` | `queue_id` | Transitions event to `occured`, sets `ends_at`, triggers `CheckoutOrderJob` |

---

## Loop Prevention Design

Infinite tool-call loops are a real failure mode in agentic systems with weak stopping conditions. The following mechanisms work together to prevent them:

### 1. `done` / `unfulfilled` = final (BaseTool, line 35)

```
CRITICAL: When your status is "done" or "unfulfilled", your response is final.
Do NOT make any further tool calls after setting either of these statuses.
```

This is the most important guard. It is injected into every sub-agent's instructions by `BaseTool#sub_agent`, overriding the agent's native instructions with `replace: true`.

### 2. Calendar queue overview STOP rule (Calendar::ChatAgent, lines 32–35)

```
- Call waiting_list and in_session_list tools (you may call both in the same turn)
- Compile the results into a single response
- Set status to "done" and STOP — do NOT call any further tools
```

Without this, a model summarising the queue would call tools, synthesise output, call another tool to "verify", and loop indefinitely. The STOP instruction closes that path.

### 3. Refusal-without-tools pattern (Customer, Provider, Calendar agents)

Each sub-agent has an explicit instruction: if the request does not match its domain, return `unfulfilled` **without calling any tools**. This prevents a sub-agent from attempting to fulfil a misrouted request and spinning on tool failures.

### 4. Orchestrator routing rule 1 — sticky routing (ChatAI, lines 57–62)

When a sub-agent returns `need feedback` or `waiting confirmation`, the orchestrator forwards the next user message to that **same** sub-agent without reclassifying. Without this, the orchestrator would re-classify after every user reply in a multi-turn flow, causing it to invoke a different sub-agent mid-workflow.

### 5. `reset_sub_agent!` on initialise (BaseTool, line 41–46)

When `query_state == "initialise"`, the previous sub-agent chat is closed. This prevents the new request from inheriting context from a prior completed workflow.

### Known risk

`mistral-small-latest` is used for all domain sub-agents. On complex multi-tool workflows, this model is more prone to ignoring the `done` = final constraint and making additional tool calls. `mistral-medium-2505` or `mistral-large-latest` (commented out in `base_agent.rb` lines 8–13) would be more reliable but more expensive. The commented-out model overrides are left as an escape hatch.

---

## Models

### `Assistant::Chat`

**File:** `app/domains/assistant/models/assistant/chat.rb`  
**Table:** `assistant_chats`

| Column | Type | Notes |
|---|---|---|
| `id` | bigint (PK) | Integer PK — compatible with `public_activity` / `audited` if needed |
| `agent` | text | Fully-qualified class name e.g. `"Assistant::ChatAI"` |
| `account_id` | bigint (FK) | Owning account (user) |
| `parent_id` | bigint (FK, self-ref) | Orchestrator chat → sub-agent chats |
| `status` | integer | `open(0)`, `active(1)`, `closed(2)`, `error(3)` |
| `assistant_ai_model_id` | bigint (FK) | Model used for this chat |
| `created_at` / `updated_at` | datetime | — |

**Associations:**
- `belongs_to :account` (optional)
- `belongs_to :parent` (self-referential, optional)
- `has_many :children` (sub-agent chats)
- `has_many :assistant_messages`
- `has_many :assistant_tool_calls` (via messages)

**Key scopes:**
- `status_open` — open chats only
- `recent` — ordered by `updated_at DESC, id DESC`
- `parent` — where `parent_id IS NULL` (orchestrator chats)
- `with_responses` — chats that have at least one assistant message

**Context window management:**

| Constant | Value | Meaning |
|---|---|---|
| `CONTEXT_WINDOW` | 40 | Max recent messages sent to inference |
| `COMPACT_THRESHOLD` | 100 | Trigger compaction when exceeded |
| `COMPACT_MODEL` | `mistral-small-latest` | Model used to generate summaries |

`compact!` is called externally (not on a callback) when `compact_needed?` returns true. It:
1. Splits messages at a user-message boundary to avoid splitting tool call/result pairs.
2. Generates a rolling summary of old messages (incorporating any prior summary).
3. Stores the summary as a `role: summary` message.

`order_messages_for_llm` (private, overrides `ruby_llm`'s default) applies the sliding window and injects the latest summary as a system message before sending to the API.

**`all_messages` / `all_tool_calls`** — flatten the orchestrator + all child chat histories into a single chronological stream. Used for audit/debugging purposes.

---

### `Assistant::Message`

**File:** `app/domains/assistant/models/assistant/message.rb`  
**Table:** `assistant_messages`

| Column | Type | Notes |
|---|---|---|
| `id` | bigint (PK) | — |
| `assistant_chat_id` | bigint (FK, NOT NULL) | Owning chat |
| `account_id` | bigint (FK) | Inherited from chat on `before_create` |
| `role` | string | `user`, `assistant`, `tool`, `system`, `app`, `summary` |
| `content` | text | Plain text content |
| `content_raw` | json | Raw structured output (Hash for schema responses) |
| `thinking_text` / `thinking_signature` / `thinking_tokens` | — | Extended thinking support |
| `input_tokens` / `output_tokens` / `cached_tokens` / `cache_creation_tokens` | integer | Token accounting |
| `assistant_ai_model_id` | bigint (FK) | Model that produced this message |
| `assistant_tool_call_id` | bigint (FK) | Linked tool call if applicable |

**Broadcast callbacks:**

```ruby
after_commit :broadcast_to_account, if: [:assistant?, :text_present?, :parent_chat?]
after_create :broadcast_to_account, if: [:user?, :text_present?, :parent_chat?]
```

Only parent-chat messages (orchestrator level) are broadcast. Sub-agent messages stay internal.

**Workaround — `extract_content` (line 81–87):**

`ruby_llm` stores schema (structured output) responses as a Hash in `content_raw`. When replaying history to the API, Mistral expects a JSON string, not a Hash. The override serialises it back to JSON.

**`has_many_attached :attachments`** — file attachment support via ActiveStorage (not yet used in any agent tool).

---

### `Assistant::ToolCall`

**File:** `app/domains/assistant/models/assistant/tool_call.rb`  
**Table:** `assistant_tool_calls`

| Column | Type | Notes |
|---|---|---|
| `id` | bigint (PK) | — |
| `tool_call_id` | string (UNIQUE) | LLM-generated tool call ID |
| `name` | string | Tool name |
| `arguments` | jsonb | Tool arguments |
| `thought_signature` | text | Extended thinking signature |
| `assistant_message_id` | bigint (FK, NOT NULL) | — |

Thin ActiveRecord wrapper around `ruby_llm`'s `acts_as_tool_call` concern.

---

### `Assistant::AIModel`

**File:** `app/domains/assistant/models/assistant/ai_model.rb`  
**Table:** `assistant_ai_models`

Stores model metadata fetched from providers: `model_id`, `name`, `provider`, `family`, `context_window`, `max_output_tokens`, `knowledge_cutoff`, `modalities`, `capabilities`, `pricing`.

Uniqueness constraint: `(provider, model_id)`.

---

## ERD Diagram

```mermaid
erDiagram
    Account {
        bigint id PK
        string email
    }
    AssistantChat {
        bigint id PK
        text agent
        integer status
        bigint account_id FK
        bigint parent_id FK
        bigint assistant_ai_model_id FK
        datetime created_at
        datetime updated_at
    }
    AssistantMessage {
        bigint id PK
        string role
        text content
        json content_raw
        integer input_tokens
        integer output_tokens
        integer cached_tokens
        bigint assistant_chat_id FK
        bigint account_id FK
        bigint assistant_ai_model_id FK
        bigint assistant_tool_call_id FK
        datetime created_at
        datetime updated_at
    }
    AssistantToolCall {
        bigint id PK
        string tool_call_id
        string name
        jsonb arguments
        bigint assistant_message_id FK
        datetime created_at
        datetime updated_at
    }
    AssistantAIModel {
        bigint id PK
        string model_id
        string name
        string provider
        integer context_window
        integer max_output_tokens
        jsonb modalities
        jsonb capabilities
        jsonb pricing
    }

    Account ||--o{ AssistantChat : "owns"
    AssistantChat ||--o{ AssistantChat : "parent_id (sub-agents)"
    AssistantChat ||--o{ AssistantMessage : "has many"
    AssistantMessage ||--o{ AssistantToolCall : "has many"
    AssistantAIModel ||--o{ AssistantChat : "used by"
    AssistantAIModel ||--o{ AssistantMessage : "used by"
    Account ||--o{ AssistantMessage : "authored"
```

---

## Chat Status State Machine

```mermaid
stateDiagram-v2
    [*] --> open : Chat.create (find_or_create_by!)
    open --> closed : status_closed! (reset_sub_agent! or idle timeout)
    open --> error : RubyLLM::BadRequestError rescued in ChatAskJob
    closed --> [*]
    error --> [*]

    note right of open
        Active inference sessions
        Reused across turns via find_by(agent, account, parent)
    end note

    note right of closed
        Sub-agent reset (query_state = initialise)
        OR 1-hour idle timeout in ChatAskJob
    end note
```

Note: `active(1)` is defined in the enum but no code path sets it. It is currently unused.

---

## Data Flow

### Typical request: "queue John"

```mermaid
flowchart TD
    A[User types: 'queue John'] --> B[ChatChannel#ask]
    B --> C[broadcast thinking: true to account]
    B --> D[ChatAskJob.perform_later account_id, data]

    D --> E{ChatAI idle > 1hr?}
    E -- yes --> F[close old ChatAI, create new]
    E -- no --> G[reuse existing ChatAI chat]
    F --> G

    G --> H[ChatAI.ask 'queue John']
    H --> I[ChatAI prompt: classify → Customer sub-agent]
    I --> J[Customer::SubAgentTool.execute query='Find John. If not found, create.' query_state='initialise']

    J --> K[reset_sub_agent! closes prior Customer::Chat if any]
    K --> L[Customer::ChatAgent.find_or_create_by! parent: chatai_chat]
    L --> M[Customer::ChatAgent.ask 'Find John. If not found, create.']

    M --> N{John found?}
    N -- yes --> O[ChatAgent returns done + Customer code CZ78J]
    N -- no --> P[ChatAgent returns need feedback: 'Confirm name?']

    O --> Q[Customer::SubAgentTool returns JSON to ChatAI]
    Q --> R[ChatAI sees done + code → multi-step: call Calendar]
    R --> S[Calendar::SubAgentTool.execute query='queue CZ78J' query_state='initialise']

    S --> T[Calendar::ChatAgent.ask 'queue CZ78J']
    T --> U[Queue tool: Customer::Record.find_by code: 'CZ78J']
    U --> V[event = to_owner.events.queue.for customer]
    V --> W[event.save context: :queue]
    W --> X[create_activity :queue]
    W --> Y[SendCustomersTodayJob.perform_later]
    W --> Z[Calendar::ChatAgent returns done + TOON queue data]

    Z --> AA[Calendar::SubAgentTool returns JSON to ChatAI]
    AA --> AB[ChatAI copies status/message/data.toon verbatim]
    AB --> AC[ChatAI structured response broadcast via Message after_commit]
    AC --> AD[ChatChannel broadcasts reply to browser WebSocket]

    P --> AE[ChatAI copies need feedback response]
    AE --> AF[broadcast to browser — user must reply]
```

---

## Background Jobs

All jobs inherit from `Assistant::BaseJob` which:
- Queues on `:assistant`
- Retries `RubyLLM::BadRequestError` up to 3 times with polynomial backoff
- Delegates `broadcast_to` to `ChatChannel`

| Job | File | Trigger | What it does |
|---|---|---|---|
| `ChatAskJob` | `jobs/assistant/chat_ask_job.rb` | `ChatChannel#ask` | Finds/creates `ChatAI` per account. Closes and reopens if idle > 1 hour. Runs inference via `chatai.ask(message)`. Sets `status_error!` on `BadRequestError`. |
| `SendAvailableProvidersJob` | `jobs/assistant/send_available_providers_job.rb` | `ChatChannel#subscribed` + Calendar tools | Broadcasts today's available providers with their in-progress queue events to the tenant stream. |
| `SendAvailableProductsServicesJob` | `jobs/assistant/send_available_products_services_job.rb` | `ChatChannel#subscribed` | Broadcasts catalog services and products to the tenant stream. **Bug: both `catalog_services` and `catalog_products` query `Catalog::Service.available` — `catalog_products` should query `Catalog::Product`.** |
| `SendCustomersTodayJob` | `jobs/assistant/send_customers_today_job.rb` | `ChatChannel#subscribed` + Calendar tools | Broadcasts today's booked customers with their events. Accepts optional `filter_customer_ids` to narrow the broadcast. |
| `SendBookingsTodayJob` | `jobs/assistant/send_bookings_today_job.rb` | Manual/WIP | WIP — note says "might not be needed". Broadcasts booked customers scoped to an account's tenant. Functionally overlaps with `SendCustomersTodayJob`. References `account.current_tenant` (non-existent method — will raise `NoMethodError`). |
| `SendOrdersTodayJob` | `jobs/assistant/send_orders_today_job.rb` | `ChatChannel#subscribed` | Broadcasts today's orders with customer and attendant context. |
| `MessageLoadJob` | `jobs/assistant/message_load_job.rb` | Deprecated | Marked `# TODO: remove`. Loads last 10 messages and broadcasts. `account.messages` assumes a `messages` association on `Account` which may not exist. |

---

## ActionCable Channel

**File:** `app/domains/assistant/channels/assistant/chat_channel.rb`

```ruby
class ChatChannel < ApplicationCable::Channel
  def subscribed
    stream_for current_account   # per-user stream
    stream_for current_tenant    # per-tenant stream (provider availability, catalog)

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

**Two stream targets:**
- `current_account` — receives `thinking`, `reply` messages (per-user inference output)
- `current_tenant` — receives `providers`, `catalog_services`, `customers`, `orders` context payloads (shared across all connected users of the same organisation)

**On subscribe:** fires four jobs immediately to hydrate the client-side context. These are all on the `:assistant` queue — all four will contend with inference jobs under load.

---

## TOON Format

**TOON (Token-Oriented Object Notation)** is a compact, indentation-based data encoding defined entirely in `ChatBaseAgent::TOON_PROMPT`. It is injected into the instructions of every agent via `#{TOON_PROMPT}`.

**Why TOON instead of JSON?**
- JSON uses quotes, braces, and commas that consume tokens without adding semantic value.
- TOON encodes the same structure with 40–70% fewer tokens, reducing inference cost on every response.
- The frontend is responsible for parsing or rendering TOON data — agent responses are not directly parsed as JSON by the backend.

**Key TOON rules:**
1. `key: value` — object field
2. `key:` alone — nested object (children indented below)
3. `key[N]: v1,v2,...` — inline primitive array
4. `key[N]{col1,col2,...}:` — tabular array (column header + rows)
5. `- value` / `- key: value` — mixed array items
6. Two-space indentation for nesting depth

**Critical behaviour:** The orchestrator's instructions require TOON strings to be passed **verbatim** through the response chain. The orchestrator must not reformat, rewrite, or interpret TOON values — especially dates, because the frontend renders those as interactive time components.

---

## Common Patterns and Conventions

### `query_state` parameter

Every sub-agent tool exposes a `query_state` parameter with three values:

| Value | Meaning | Effect |
|---|---|---|
| `initialise` | Start a new task | Calls `reset_sub_agent!` — closes existing sub-agent chat |
| `instruction` | New instruction to an in-progress task | Sub-agent chat reused |
| `reply` | User reply to a sub-agent prompt | Sub-agent chat reused |

The orchestrator controls this parameter — the sub-agent tool does not infer state from context.

### Tenant isolation in tools

Calendar tools use `Organization.current.events` to scope queries to the active tenant. This relies on `ros-apartment` having already switched the schema before the job runs. `ChatAskJob` does not explicitly call `organization.switch!` — it relies on `Current.organization = Organization.current` which is set by the application middleware for web requests but may not be set correctly in background job context if the middleware is not invoked.

### Activity logging

Tool actions create `PublicActivity` records:
- `Queue` → `:queue` or `:re_assigned`
- `StartSession` → `:session_started`
- `FinishSession` → `:session_ended`
- `Customer::Create` → `:create`

Owner is always `@chat.account` (the authenticated user). Recipient varies by tool.

### `halt` vs `return`

`ConversationalSubAgentTool` uses `halt(response.content.to_json)` while `Customer::SubAgentTool`, `Provider::SubAgentTool`, and `Calendar::SubAgentTool` return the expression `(response.content.to_json)` without `halt`. This is a minor inconsistency — `halt` signals to `ruby_llm` to stop the tool chain immediately; omitting it may allow the framework to continue. Functionally equivalent in current usage because sub-agent tool calls are terminal operations, but the inconsistency warrants alignment.

---

## Gotchas and Non-obvious Behaviour

### 1. Personality resolves per-request — with a memoization nuance

`ConversationalAgent` uses `instructions do ... end` (block form). The block is a `Proc` stored at class definition time and evaluated via `instance_exec` inside `apply_configuration`, which runs on every `find_or_create_by!` call. `Time.current.month` therefore resolves at the moment of each new request — personality rotates at month boundaries without an app restart.

**The nuance:** `BaseTool#sub_agent` memoizes the resolved agent via `@sub_agent ||= find_sub_agent`. If a `BaseTool` instance persisted across requests, the personality would be frozen to the month it was first resolved. It does not: `ChatAI`'s `tools do ... end` block re-instantiates all sub-agent tools on every `apply_configuration` call, so memoization never spans a month boundary in normal operation.

### 2. Sub-agent chats are NOT scoped to a session

`find_or_create_by!` finds any `status_open` chat matching `(agent, account, parent)`. If a user abandons a multi-turn workflow and starts a new one, they will resume the old sub-agent chat unless `query_state: initialise` is sent. The orchestrator is responsible for sending `initialise` on the first call of each new request — if it fails to do so (e.g., misclassification recovery), state leaks across requests.

### 3. `mistral-small-latest` loop risk on complex Calendar workflows

The Calendar agent has the most complex instruction set (5 tools, multiple code type distinctions, 6 workflow procedures). `mistral-small-latest` is more likely to ignore the `done` = final constraint and call additional tools. The `Queue overview STOP rule` and `updated_waiting_list` / `updated_in_session_list` helper methods in `Calendar::ChatAgent::Tools::Base` exist specifically to limit post-action tool calls, but they do not fully eliminate the risk.

### 4. No orders sub-agent

The orchestrator explicitly handles this: "there is no sub-agent for orders, billing, or payments" — the Conversational sub-agent explains the absence. `SendOrdersTodayJob` broadcasts order data to the frontend for display, but no agent can act on orders.

### 5. `SendAvailableProductsServicesJob` bug

`app/domains/assistant/jobs/assistant/send_available_products_services_job.rb` lines 14–17: both `catalog_services` and `catalog_products` query `Catalog::Service.available`. The `catalog_products` block should query `Catalog::Product` (or equivalent). This means the frontend receives duplicate service data and no product data.

### 6. `SendBookingsTodayJob` is broken

`app/domains/assistant/jobs/assistant/send_bookings_today_job.rb` line 9: calls `account.current_tenant` — `Account` has no `current_tenant` method. This job will raise `NoMethodError` if called. The comment "WIP, might not be needed" suggests it was never completed. `MessageLoadJob` is similarly marked for removal (line 3).

### 7. `ChatAskJob` tenant context

`ChatAskJob#perform` sets `Current.account` and `Current.organization = Organization.current` (line 10–11) but does not call `organization.switch!`. Tenant schema switching depends on the middleware having already run, which is true for web requests but not reliable for all GoodJob worker configurations. If a worker processes a job outside the request cycle without explicit schema switching, `Organization.current` returns the public schema and all tenant queries will fail silently or return wrong data.

### 8. Context compaction is not triggered automatically

`Chat#compact!` and `Chat#compact_needed?` exist but nothing calls them. There is no `after_save` hook, no scheduled job, and no call site in `ChatAskJob`. At 100+ messages per chat, context will balloon until inference latency and cost degrade. The compaction infrastructure is built but not wired up.

---

## Known Constraints and TODOs

| Item | Location | Status |
|---|---|---|
| No orders/billing sub-agent | `chat_ai.rb` line 43 | By design — Conversational agent explains absence |
| ConversationalAgent TODO: summary tools | `conversational_agent.rb` line 15 | Pending |
| `SendBookingsTodayJob` broken (`account.current_tenant`) | `send_bookings_today_job.rb` line 9 | WIP/broken |
| `MessageLoadJob` marked for removal | `message_load_job.rb` line 3 | TODO: delete |
| `SendAvailableProductsServicesJob` products bug | `send_available_products_services_job.rb` lines 16–17 | Bug |
| Context compaction not wired | `chat.rb` lines 49–64 | Infrastructure exists, not triggered |
| `active(1)` enum value unused | `chat.rb` line 17 | Dead enum state |
| Personality resolves per-request via `instance_exec`; memoized within a `BaseTool` instance but fresh per request | `conversational_agent.rb` line 117 | Working as intended |
| `mistral-small-latest` loop risk | All domain sub-agents | Acceptable risk, escape hatch in `base_agent.rb` lines 8–13 |
| `halt` inconsistency in sub-agent tools | `conversational_sub_agent_tool.rb` vs domain tools | Minor — should be aligned |

---

## Plan-Execute Multi-Agent Orchestration

Added in April 2026. Enables `ChatAI` to handle complex multi-domain requests (3+ sub-agent operations, or conditional sequences beyond the existing queue-by-name workflow) by generating a structured execution plan, persisting it, and running it step-by-step in the background with per-step progress broadcasts.

### Components

#### `Assistant::ExecutionPlan` (AR model)
- **Table:** `assistant_execution_plans` — `chat_id` FK, `account_id`, integer `status`, JSONB `steps[]`
- **Status enum:** `pending → running → paused / completed / failed`
- **Step schema (each element in `steps` JSONB):**
  ```json
  { "id": "step_1", "domain": "customer", "intent": "create patient",
    "query": "Create patient Maria", "dependencies": ["step_0"],
    "status": "pending", "result": null, "error": null }
  ```
- **Key helpers:** `next_runnable_steps` (dependency-aware), `mark_step!(id, status:, result:, error:)`, `all_completed?`, `completed_step_count`

#### `Assistant::PlanSchema`
`RubyLLM::Schema` subclass used to get structured plan output from the LLM. Defines a `steps` array with `id`, `domain`, `intent`, `query`, and nested `dependencies` array.

#### `Assistant::PlanBuilder`
One-shot LLM call (Mistral Small) that takes the user's message and returns a validated, persisted `ExecutionPlan`. Validates:
- All step domains must be in `VALID_DOMAINS` (`customer`, `provider`, `calendar`, `commerce`, `conversational`)
- Commerce steps are terminal — no other step may declare a dependency on a commerce step (`CommerceTerminalViolation`)

#### `Assistant::PlannerTool`
`BaseTool` registered first in `ChatAI`. When called:
1. Instantiates `PlanBuilder` to generate the plan
2. Enqueues `PlanExecutorJob`
3. Injects an assistant confirmation message
4. Halts with `{status: "done"}`
Uses the inject-then-halt pattern (see ADR 0011).

#### `Assistant::PlanExecutorJob`
`BaseJob` (GoodJob, `:assistant` queue). Finds the `ExecutionPlan` by ID and calls `PlanExecutor#run`.

#### `Assistant::PlanExecutor`
Core execution engine. On `#run`:
1. **Tenant guard** — raises `"Tenant mismatch"` if `Apartment::Tenant.current` doesn't match the account's organization tenant
2. Transitions plan to `running`
3. **Loop:** calls `next_runnable_steps` → dispatches each via `DOMAIN_TOOL_MAP` → marks step completed/failed → broadcasts progress
4. If a step fails: marks plan `paused`, injects a message with retry instructions ("Reply **retry** to continue")
5. If all complete: calls `synthesize_and_broadcast` — builds a summary message from step results, extracts the last TOON string from step results, injects as an assistant message, marks plan `completed`

**`DOMAIN_TOOL_MAP`:**
```ruby
{ "customer" => Customer::SubAgentTool, "provider" => Provider::SubAgentTool,
  "calendar" => Calendar::SubAgentTool, "commerce" => Commerce::SubAgentTool,
  "conversational" => ConversationalSubAgentTool }
```
Each tool is called with `execute(query: step["query"], query_state: "initialise")`.

**Broadcasts** (via `Assistant::ChatChannel.broadcast_to(account, ...)`) — sent at each step start and completion:
```ruby
{ thinking: false, step_progress: { step_id:, domain:, intent:, status:, message: } }
```

#### `Assistant::RetryPlanTool`
`BaseTool` registered second in `ChatAI`. Handles paused plan resumption:
- **retry/continue/resume** — resets all failed steps to `pending`, updates plan status to `pending`, re-enqueues `PlanExecutorJob`
- **cancel** — marks plan `failed`, injects a summary of completed steps

### Routing Rules (in `ChatAI` instructions)

Two rules prepended before all other routing instructions:

**RULE 0 — MULTI-DOMAIN PLANNING:** If the request requires 3+ independent sub-agent operations across different domains, or a conditional sequence beyond the queue-by-name workflow, call `planner` (passing the full original message).

**RULE 0b — PAUSED PLAN RESUMPTION:** If the user says "retry", "continue", "resume", or "cancel" and context suggests a paused workflow, call `retry_plan`.

### Step Lifecycle

```
pending → running → completed
                 ↘ failed → (plan paused) → pending (on retry) → running → completed
```

### Files

| Path | Role |
|---|---|
| `db/migrate/20260413000001_create_assistant_execution_plans.rb` | Table + indexes |
| `db/migrate/20260413000002_remove_account_fk_from_execution_plans.rb` | Drop cross-schema FK on account_id |
| `app/domains/assistant/models/assistant/execution_plan.rb` | AR model |
| `app/domains/assistant/ai_agents/assistant/plan_schema.rb` | LLM output schema |
| `app/domains/assistant/ai_agents/assistant/plan_builder.rb` | One-shot LLM → `ExecutionPlan` |
| `app/domains/assistant/ai_agents/assistant/planner_tool.rb` | `ChatAI` tool — builds plan, enqueues job |
| `app/domains/assistant/jobs/assistant/plan_executor_job.rb` | GoodJob job wrapper |
| `app/domains/assistant/ai_agents/assistant/plan_executor.rb` | Step traversal, broadcasts, synthesis |
| `app/domains/assistant/ai_agents/assistant/retry_plan_tool.rb` | Resume or cancel paused plan |
