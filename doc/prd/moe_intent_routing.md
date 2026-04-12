# PRD: MoE Intent Routing Pre-Filter

**Status:** Implemented
**Created:** 2026-04-12
**Domain:** `app/domains/assistant/`
**Priority:** Performance enhancement

---

## 1. Background and Motivation

### 1.1 The Problem

Every user message — even a simple "show the waiting list" or "hello" — goes through a full `mistral-small-latest` LLM inference cycle inside `Assistant::ChatAI` just to decide which SubAgentTool to call. That routing decision costs one full LLM round-trip (~500–1500ms, plus API cost) before any actual work begins.

```
# Current flow (every message)
User → ChatAskJob → ChatAI LLM inference → tool selection → SubAgentTool → sub-agent LLM → response
                     ^^^^^^^^^^^^^^^^^^^
                     unnecessary for obvious single-domain messages
```

For high-confidence single-domain messages — "queue Maria", "show waiting list", "hello", "add SVC-001 to ORD-2026-0001" — the routing answer is deterministic. No LLM reasoning is required.

### 1.2 The Solution

Insert a **lightweight embedding-based classifier** (Mixture of Experts pre-filter) in `ChatAskJob` before `chatai.ask`. If classification confidence is high enough and safety guards pass, the message is routed directly to the appropriate SubAgentTool, bypassing the ChatAI LLM inference entirely.

```
# MoE flow (high-confidence single-domain messages)
User → ChatAskJob → embedding similarity (~5ms, CPU) → SubAgentTool → sub-agent LLM → response
                     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
                     replaces full ChatAI LLM inference

# Fallback (ambiguous, multi-domain, or active conversation)
User → ChatAskJob → embedding similarity → [guards fail] → ChatAI LLM inference → SubAgentTool → ...
```

### 1.3 Embedding Infrastructure

The codebase already has `VectorEmbedding::Model.embed(input)` (in `app/models/concerns/vector_embedding.rb`) using `Informers.pipeline("embedding", "intfloat/multilingual-e5-large")`. The model is memoized at first call. No new dependencies are required.

---

## 2. Scope

### In Scope

- `Assistant::DomainCentroids` — domain example queries + centroid computation at boot time
- `Assistant::IntentClassifier` — cosine similarity classification with confidence + margin thresholds
- `Assistant::IntentRouter` — guards + SubAgentTool dispatch
- `ChatAskJob` update — one conditional branch before `chatai.ask`
- Structured logging of classification decisions
- RSpec unit + integration coverage

### Out of Scope

- Frontend changes (none required)
- Changes to any SubAgentTool, ChatAgent, or ChatAI (none required)
- Parallel sub-agent execution
- Fine-tuned classification model (embedding similarity is sufficient for this domain)
- A/B testing or gradual rollout infrastructure

---

## 3. Architecture

### 3.1 Component Overview

```
ChatAskJob#perform
     │
     ▼
Assistant::IntentRouter
     │
     ├─ IntentClassifier.classify(message)
     │       │
     │       ├─ DomainCentroids.for(domain)  ← pre-computed at boot
     │       └─ VectorEmbedding::Model.embed  ← existing infrastructure
     │
     ├─ Guards:
     │   ├─ domain MoE-eligible? (Calendar, Commerce, Conversational only)
     │   ├─ confidence >= CONFIDENCE_THRESHOLD?
     │   ├─ margin >= MARGIN_THRESHOLD?
     │   ├─ no active sub-agent conversation? (need_feedback / waiting_confirmation)
     │   └─ no paused ExecutionPlan?
     │
     ├─ [all pass] → SubAgentTool.new(chat: chatai).execute(query:, query_state: "initialise")
     │                 (inject+halt fires → user sees response)
     │
     └─ [any fail] → chatai.ask(message)  ← existing supervisor path
```

### 3.2 Why SubAgentTool (not ChatAgent directly)

SubAgentTool encapsulates the complete lifecycle of interacting with a sub-agent:
- `find_or_create_by!` with correct `parent:` / `account:`
- `with_schema(SubAgentResponse)` setup
- `with_instructions(...)` setup
- Halt passthrough detection
- `@chat.add_message(role: :assistant, ...)` inject + broadcast

Calling ChatAgent directly would duplicate all of this. The `halt` return value from SubAgentTool is irrelevant when called outside a tool loop — it's discarded since the broadcast already happened via `add_message` before `halt` was called.

### 3.3 Eligible Domains

Only **terminal** SubAgentTools are MoE-eligible:

| Domain | MoE-eligible | Reason |
|---|---|---|
| `calendar` | ✅ Yes | Terminal — always the last step |
| `commerce` | ✅ Yes | Terminal — always single-step |
| `conversational` | ✅ Yes | Terminal — always single-step |
| `customer` | ❌ No | Intermediate — may chain to Calendar (queue-by-name) |
| `provider` | ❌ No | Intermediate — may chain to Calendar (start-session) |

Routing Customer or Provider via MoE would bypass ChatAI's multi-step chaining logic, breaking queue-by-name and start-session workflows.

---

## 4. Component Specifications

### 4.1 `Assistant::DomainCentroids`

Pre-computes embedding centroids for each domain from representative example queries. Computed once at first access (lazy, memoized). Stored in memory — no DB.

**Example queries per domain:**

```ruby
DOMAIN_EXAMPLES = {
  calendar: [
    "show waiting list", "show queue", "who is waiting",
    "queue John", "add patient to queue", "queue new customer Maria",
    "start session", "start session for John", "begin session WW9iE",
    "finish session", "end session", "complete session WW9iE",
    "in session list", "who is in session", "show in-session"
  ],
  commerce: [
    "add service to order", "add SVC-001 to ORD-2026-0001",
    "remove line item", "void SVC-001 from order",
    "finalize checkout", "complete order", "finalize ORD-2026-0001",
    "add product PRD-001 to order", "checkout"
  ],
  conversational: [
    "hello", "hi", "good morning", "how are you",
    "what can you do", "help", "thank you", "thanks",
    "show today's summary", "give me a report", "daily report",
    "who is available today", "today's overview", "status report",
    "what happened today", "show dashboard"
  ]
}.freeze
```

**Centroid computation:**

```ruby
def self.for(domain)
  @centroids ||= {}
  @centroids[domain] ||= compute_centroid(DOMAIN_EXAMPLES.fetch(domain))
end

def self.compute_centroid(examples)
  embeddings = examples.map { |e| VectorEmbedding::Model.embed(e) }
  dimension  = embeddings.first.size
  centroid   = Array.new(dimension, 0.0)
  embeddings.each { |emb| emb.each_with_index { |v, i| centroid[i] += v } }
  centroid.map! { |v| v / embeddings.size }
  normalize(centroid)
end
```

Centroids are L2-normalized so cosine similarity reduces to a dot product.

### 4.2 `Assistant::IntentClassifier`

Classifies a message against all eligible domain centroids. Returns a result struct with the top domain, confidence score, and margin over the second-best.

```ruby
CONFIDENCE_THRESHOLD = 0.72
MARGIN_THRESHOLD     = 0.08

Result = Data.define(:domain, :score, :margin, :confident?)

def self.classify(message)
  embedding   = VectorEmbedding::Model.embed(message)
  scores      = DomainCentroids::DOMAIN_EXAMPLES.keys.to_h do |domain|
    [domain, cosine_similarity(embedding, DomainCentroids.for(domain))]
  end
  sorted      = scores.sort_by { |_, v| -v }
  top_domain, top_score = sorted[0]
  _, second_score       = sorted[1] || [nil, 0.0]
  margin = top_score - second_score

  Result.new(
    domain:     top_domain,
    score:      top_score,
    margin:,
    confident?: top_score >= CONFIDENCE_THRESHOLD && margin >= MARGIN_THRESHOLD
  )
end
```

**Threshold rationale:**
- `CONFIDENCE_THRESHOLD = 0.72` — `intfloat/multilingual-e5-large` cosine scores cluster around 0.65–0.90 for on-topic messages. 0.72 catches clear intent while rejecting vague ones.
- `MARGIN_THRESHOLD = 0.08` — prevents routing when two domains score similarly (ambiguous message). E.g. "queue new patient and finalize the order" would score high on both Calendar and Commerce — the small margin triggers fallback to ChatAI.
- Both thresholds are constants extracted for easy tuning after observing production logs.

### 4.3 `Assistant::IntentRouter`

Orchestrates classification, applies safety guards, and dispatches.

```ruby
MOE_TOOL_MAP = {
  calendar:       -> (chat) { Calendar::SubAgentTool.new(chat:) },
  commerce:       -> (chat) { Commerce::SubAgentTool.new(chat:) },
  conversational: -> (chat) { Assistant::ConversationalSubAgentTool.new(chat:) }
}.freeze

def initialize(chatai, message)
  @chatai  = chatai
  @message = message
end

def routed?
  result = IntentClassifier.classify(@message)
  return false unless result.confident?
  return false unless MOE_TOOL_MAP.key?(result.domain)
  return false if active_conversation?
  return false if paused_plan?

  @classification = result
  true
end

def execute
  tool = MOE_TOOL_MAP[@classification.domain].call(@chatai)
  tool.execute(query: @message, query_state: "initialise")
  log_routing(:moe, @classification)
end
```

**Guard: active conversation**

If any child sub-agent chat has its last assistant message with `status: need_feedback` or `status: waiting_confirmation`, the user's reply must go through ChatAI (routing rule 2 in the supervisor prompt).

```ruby
def active_conversation?
  @chatai.children.any? do |child|
    last = child.assistant_messages.by("assistant").order(:id).last
    next false unless last

    content = last.content_raw.is_a?(Hash) ? last.content_raw : (JSON.parse(last.content.to_s) rescue {})
    %w[need_feedback waiting_confirmation need\ feedback waiting\ confirmation].include?(content["status"].to_s)
  end
end
```

**Guard: paused plan** (only relevant after Plan-Execute layer is implemented)

```ruby
def paused_plan?
  return false unless defined?(Assistant::ExecutionPlan)

  Assistant::ExecutionPlan.where(chat: @chatai, status: :paused).exists?
end
```

### 4.4 `ChatAskJob` update

```ruby
def ask(message)
  router = Assistant::IntentRouter.new(chatai, message)
  if router.routed?
    router.execute
  else
    @reply = chatai.ask(message)
  end
end
```

---

## 5. Logging

Every classification decision is logged for threshold tuning and debugging:

```ruby
def log_routing(path, classification)
  Rails.logger.info(
    "[MoE] path=#{path} domain=#{classification.domain} " \
    "score=#{classification.score.round(4)} margin=#{classification.margin.round(4)} " \
    "account_id=#{@chatai.account_id}"
  )
end
```

Log both routed and fell-through decisions so thresholds can be tuned from production data.

---

## 6. Testing Plan

### Unit: `Assistant::DomainCentroids`
- Returns a vector of the correct dimensionality for each domain
- Returns the same object on repeated calls (memoized)
- Centroid is L2-normalized (magnitude ≈ 1.0)

### Unit: `Assistant::IntentClassifier`
- Returns `confident?: true` for unambiguous domain messages above threshold
- Returns `confident?: false` for ambiguous messages (low margin)
- Returns `confident?: false` for messages below confidence threshold
- Stub `VectorEmbedding::Model.embed` in unit tests to avoid loading the model

### Unit: `Assistant::IntentRouter`
- `routed?` returns false for Customer/Provider domain (not in MOE_TOOL_MAP)
- `routed?` returns false when `active_conversation?` is true
- `routed?` returns false when `paused_plan?` is true
- `execute` calls the correct SubAgentTool with the message

### Integration: `ChatAskJob`
- High-confidence Calendar message routes via MoE (SubAgentTool called directly, `chatai.ask` not called)
- Low-confidence message falls through to `chatai.ask`
- Active conversation message falls through to `chatai.ask`

---

## 7. Implementation Task List

### Phase 1 — Foundation

| # | Task | File | Deliverable |
|---|---|---|---|
| 1 | Create `Assistant::DomainCentroids` | `app/domains/assistant/ai_agents/assistant/domain_centroids.rb` | Example queries, centroid computation, L2 normalization, memoization |
| 2 | Create `Assistant::IntentClassifier` | `app/domains/assistant/ai_agents/assistant/intent_classifier.rb` | Cosine similarity, classify method, `Result` struct, thresholds |
| 3 | Create `Assistant::IntentRouter` | `app/domains/assistant/ai_agents/assistant/intent_router.rb` | Guards, `MOE_TOOL_MAP`, `routed?`, `execute`, logging |

### Phase 2 — Integration

| # | Task | File | Deliverable |
|---|---|---|---|
| 4 | Update `ChatAskJob#ask` | `app/domains/assistant/jobs/assistant/chat_ask_job.rb` | One conditional branch using IntentRouter |

### Phase 3 — Tests

| # | Task | File | Deliverable |
|---|---|---|---|
| 5 | Unit specs: `DomainCentroids` + `IntentClassifier` | `spec/domains/assistant/ai_agents/assistant/intent_classifier_spec.rb` | Dimensionality, memoization, confidence/margin logic |
| 6 | Unit + integration specs: `IntentRouter` + `ChatAskJob` | `spec/domains/assistant/ai_agents/assistant/intent_router_spec.rb` | Guards, dispatch, fallthrough |

---

## 8. Open Questions

1. **Threshold calibration** — `CONFIDENCE_THRESHOLD = 0.72` and `MARGIN_THRESHOLD = 0.08` are initial estimates for `intfloat/multilingual-e5-large`. These should be validated against a sample of real production messages before enabling in production. The logging in `IntentRouter` produces the data needed for this.

2. **Example query language** — `intfloat/multilingual-e5-large` is multilingual. If the app is used in a non-English locale, the example queries in `DomainCentroids` should include representative phrases in the primary locale for better centroid accuracy.

3. **Model load time** — `VectorEmbedding::Model.embed` loads `intfloat/multilingual-e5-large` on first call (~1–2s). This is already happening today (for `set_embedding` callbacks). No change to startup behaviour.

4. **Shadow mode** — consider running IntentRouter in shadow mode first (classify but always fall through, log the would-have-routed decisions) to validate thresholds before enabling live routing.
