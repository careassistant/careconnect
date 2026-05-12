# PRD: Plan-Execute Multi-Agent Orchestration Layer

**Status:** Superseded — see `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md`
**Created:** 2026-04-12
**Superseded:** 2026-05-10
**Domain:** `app/domains/assistant/`
**Priority:** Post-MVP enhancement

---

> **Status: superseded** by `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md`.
> v2 uses an inline Planner with sequential execution and a single confirmation,
> persisting only via the `ai_session` JSONB on `Assistant::Chat`. No `ExecutionPlan`
> AR model, no `PlanExecutorJob`. The artifacts described in this document
> (`PlannerTool`, `RetryPlanTool`, `PlanExecutor`, `PlanBuilder`, `PlanSchema`,
> `Assistant::ExecutionPlan`, `PlanExecutorJob`) remain in the v1 supervisor
> path. They will be removed when v1 is sunset (Phase 9 of the v2 spec).

---

## 1. Background and Motivation

### 1.1 Current Architecture

CareConnect's AI orchestration uses a **Supervisor pattern**: `Assistant::ChatAI` receives a user message, classifies intent, and delegates to one of five domain sub-agents via tool calls:

- `ConversationalSubAgentTool` → `ConversationalAgent`
- `Calendar::SubAgentTool` → `Calendar::ChatAgent`
- `Commerce::SubAgentTool` → `Commerce::ChatAgent`
- `Customer::SubAgentTool` → `Customer::ChatAgent`
- `Provider::SubAgentTool` → `Provider::ChatAgent`

Each sub-agent handles one domain in isolation. Multi-step cross-domain workflows (e.g. queue-by-name: Customer resolves code → Calendar queues) are handled by the supervisor chaining two sequential tool calls in-context.

### 1.2 Problem Statement

The supervisor pattern breaks down under three conditions:

1. **3+ domain workflows.** A request like "Register the new patient John Doe, add him to Dr. Reyes' queue, and bill him for the consultation" requires Customer (create), Calendar (queue), and Commerce (checkout) — three domains in one turn. The supervisor has no mechanism to plan, checkpoint, or partially recover these. If the Calendar step fails after Customer succeeds, the supervisor has no way to resume from the Calendar step; it either reruns everything or gives up.

2. **Conditional mid-flow branching.** A request like "If John Doe already exists, queue him; otherwise, create him then queue him" requires reading the result of one step before deciding the next. The supervisor's tool-call loop is stateless across turns — it cannot checkpoint decisions for later resumption.

3. **Context window pressure.** Each sub-agent call appends tool messages to the supervisor's context. A complex 4-step workflow risks pushing the supervisor's context past `mistral-small-latest`'s effective reasoning window, degrading response quality on the final synthesis.

### 1.3 Goal

Add a **Plan-Execute layer** that intercepts complex multi-domain requests before they reach the supervisor's inline tool-call loop, generates a structured execution plan, persists it, and executes it step-by-step in the background — with checkpointing, partial failure recovery, and live progress feedback to the user.

---

## 2. Scope

### In Scope

- New `Assistant::ExecutionPlan` AR model with step lifecycle management
- New `Assistant::PlanBuilder` service (single LLM call → structured plan JSON)
- New `Assistant::PlannerTool` registered in `ChatAI` tools block
- New `Assistant::PlanExecutorJob` (GoodJob background job)
- New `Assistant::PlanExecutor` service (step traversal + domain tool dispatch)
- New `Assistant::RetryPlanTool` for paused plan resumption
- System prompt updates to `ChatAI` for planner routing rules
- Per-step progress broadcasts via existing `ChatChannel`
- RSpec integration coverage

### Out of Scope

- Frontend UI changes for displaying step progress (broadcasts are emitted; display is a separate frontend task)
- MoE pre-filter / embedding-based routing (separate PRD)
- Automatic rollback of completed steps (not feasible — domain operations have real-world side-effects)
- Parallel step execution (deferred — `mistral-small-latest` sub-agents share state via `@chat`)
- Plan versioning or audit history UI

---

## 3. User Stories

**US-1:** As a clinic receptionist, when I say "Register Maria Santos, queue her with Dr. Reyes, and start her session", I want the assistant to handle all three steps automatically and tell me when each one is done, so I don't have to send three separate messages.

**US-2:** As a receptionist, when one step in a multi-step workflow fails (e.g. the patient already exists), I want to be told exactly which step failed and what succeeded, so I know what I still need to do.

**US-3:** As a receptionist, when a multi-step plan is paused due to a failure, I want to be able to say "retry" to continue from the failed step without restarting the whole workflow.

**US-4:** As a developer, I want every execution plan persisted in the database with step-level status so I can debug and audit what happened during a complex workflow.

---

## 4. Architecture Overview

```
User message
     │
     ▼
ChatAI (Supervisor)
     │
     ├─ simple / single-domain ──────────────► existing SubAgentTool (unchanged)
     │
     └─ 3+ domains / conditional multi-step ─► PlannerTool
                                                    │
                                                    ▼
                                              PlanBuilder
                                         (1 LLM call → PlanSchema)
                                                    │
                                                    ▼
                                         Assistant::ExecutionPlan (DB)
                                                    │
                                                    ▼
                                         PlanExecutorJob (GoodJob)
                                                    │
                                          ┌─────────┴─────────┐
                                          │   PlanExecutor     │
                                          │  ┌─────────────┐  │
                                          │  │   Step 1    │──┼──► Calendar::SubAgentTool
                                          │  │   Step 2    │──┼──► Customer::SubAgentTool
                                          │  │   Step 3    │──┼──► Commerce::SubAgentTool
                                          │  └─────────────┘  │
                                          └─────────┬─────────┘
                                                    │
                                          per-step: ChatChannel.broadcast_to
                                          on done:  @chat.add_message(:assistant)
                                          on fail:  @chat.add_message(:assistant) + plan.paused!
```

### Key Design Constraints Inherited from Existing Architecture

- All user-visible messages must be `role: :assistant` on the parent chat (`parent_id: nil`) to trigger `after_commit :broadcast_to_account` in `Assistant::Message`.
- `halt(content)` stops the ruby_llm agent loop — used by `PlannerTool` to terminate the ChatAI turn after enqueueing the job.
- Sub-agents are persisted as child `Assistant::Chat` records. `PlanExecutor` invokes `SubAgentTool` instances directly, not through `ChatAI`.
- Multi-tenancy: all DB operations must run inside `Apartment::Tenant.switch` with the correct schema. `CurrentAttributesForActiveJob` handles `Current.account` propagation.
- Commerce is **always terminal** — no step may declare a dependency on a Commerce step. This preserves the existing `COMMERCE RULE` in `ChatAI`'s prompt.

---

## 5. Data Model

### 5.1 `assistant_execution_plans` Table

```ruby
create_table :assistant_execution_plans do |t|
  t.references :chat,    null: false, foreign_key: { to_table: :assistant_chats }
  t.references :account, null: false, foreign_key: true
  t.integer    :status,  null: false, default: 0
  t.jsonb      :steps,   null: false, default: []
  t.timestamps
end

add_index :assistant_execution_plans, :status
add_index :assistant_execution_plans, [:chat_id, :status]
```

**Status enum:**

| Value | Integer | Meaning |
|---|---|---|
| `pending` | 0 | Created, not yet started |
| `running` | 1 | Executor is actively processing steps |
| `paused` | 2 | A step failed; waiting for user action |
| `completed` | 3 | All steps finished successfully |
| `failed` | 4 | Terminal failure (non-recoverable error) |

### 5.2 Step Schema (JSONB)

Each element in the `steps` array:

```json
{
  "id": "step_1",
  "domain": "customer",
  "intent": "create_patient",
  "query": "Create a new patient named Maria Santos, phone 09171234567",
  "dependencies": [],
  "status": "pending",
  "result": null,
  "error": null
}
```

**Step status values:** `pending`, `running`, `completed`, `failed`, `skipped`

**Domain values (must match `DOMAIN_TOOL_MAP`):** `"customer"`, `"provider"`, `"calendar"`, `"commerce"`, `"conversational"`

**Dependencies:** array of step `id` strings that must be `completed` before this step can run. Empty array = no dependencies = eligible immediately.

### 5.3 `Assistant::ExecutionPlan` Model

```ruby
# app/domains/assistant/models/assistant/execution_plan.rb
module Assistant
  class ExecutionPlan < ApplicationRecord
    belongs_to :chat,    class_name: "Assistant::Chat"
    belongs_to :account

    enum :status, { pending: 0, running: 1, paused: 2, completed: 3, failed: 4 }

    # Step accessors
    def next_runnable_steps
      completed_ids = steps.select { |s| s["status"] == "completed" }.map { |s| s["id"] }
      steps.select do |s|
        s["status"] == "pending" &&
          s["dependencies"].all? { |dep| completed_ids.include?(dep) }
      end
    end

    def step_by_id(id)
      steps.find { |s| s["id"] == id }
    end

    def mark_step!(id, status:, result: nil, error: nil)
      updated = steps.map do |s|
        next s unless s["id"] == id
        s.merge("status" => status.to_s, "result" => result, "error" => error)
      end
      update!(steps: updated)
    end

    def all_completed?
      steps.all? { |s| %w[completed skipped].include?(s["status"]) }
    end

    def completed_step_count
      steps.count { |s| s["status"] == "completed" }
    end
  end
end
```

---

## 6. Component Specifications

### 6.1 `Assistant::PlanSchema`

A `RubyLLM::Schema` class used by `PlanBuilder` to constrain the LLM's plan generation output.

```ruby
# app/domains/assistant/ai_agents/assistant/plan_schema.rb
module Assistant
  class PlanSchema < RubyLLM::Schema
    array :steps do
      string :id,           description: "Unique step identifier e.g. step_1, step_2"
      string :domain,       description: "One of: customer, provider, calendar, commerce, conversational"
      string :intent,       description: "Short human-readable description of what this step does"
      string :query,        description: "Full natural language instruction to pass to the domain sub-agent"
      array  :dependencies, description: "List of step ids that must complete before this step runs" do
        string :step_id
      end
    end
  end
end
```

### 6.2 `Assistant::PlanBuilder`

A plain Ruby service. Makes a **single, non-persisted** `RubyLLM.chat` call using `mistral-small-latest` with `PlanSchema` as the structured output. Validates the output, then saves an `ExecutionPlan`.

**Inputs:** `chat:` (`Assistant::Chat`), `user_message:` (String)

**Responsibilities:**
1. Build a planning prompt that includes the user message and the list of available domains with their capabilities (pulled from each `ChatAgent::CAPABILITIES` constant).
2. Call `RubyLLM.chat(model: "mistral-small-latest").with_schema(PlanSchema).ask(planning_prompt)`.
3. Parse the structured response into a steps array.
4. Validate: each `domain` must be in `DOMAIN_TOOL_MAP.keys`. If validation fails, raise `PlanBuilder::InvalidPlanError`.
5. Validate: no step may declare a dependency on a `commerce` step (raises `PlanBuilder::CommerceTerminalViolation`).
6. Validate: if Commerce is present, it must be the last step with no dependents.
7. Call `ExecutionPlan.create!(chat:, account: chat.account, status: :pending, steps: parsed_steps)`.
8. Return the saved `ExecutionPlan`.

**Error classes:**
- `PlanBuilder::InvalidPlanError` — invalid domain or malformed step
- `PlanBuilder::CommerceTerminalViolation` — Commerce step has dependents

### 6.3 `Assistant::PlannerTool`

Registered as the **first tool** in `ChatAI`'s tools block to give it routing priority.

```ruby
# app/domains/assistant/ai_agents/assistant/planner_tool.rb
module Assistant
  class PlannerTool < BaseTool
    description "Multi-domain workflow planner. Use when the request requires 3 or more " \
                "independent sub-agent operations, or a conditional multi-domain sequence " \
                "that cannot be expressed as the existing queue-by-name workflow."

    param :query, desc: "The user's full original request", required: true

    def execute(query:)
      plan = PlanBuilder.new(chat: @chat, user_message: query).call
      PlanExecutorJob.perform_later(plan.id)

      message = "Got it — I've broken your request into #{plan.steps.size} steps and started working on them. " \
                "I'll update you as each step completes."
      @chat.add_message(role: :assistant, content: message)
      halt({ status: :done, message: }.to_json)
    rescue PlanBuilder::InvalidPlanError => e
      halt({ status: :unfullfilled, message: "Could not plan your request: #{e.message}" }.to_json)
    rescue => e
      halt({ status: :unfullfilled, message: "Planning error: #{e.message}" }.to_json)
    end
  end
end
```

### 6.4 `Assistant::PlanExecutorJob`

```ruby
# app/domains/assistant/jobs/assistant/plan_executor_job.rb
module Assistant
  class PlanExecutorJob < BaseJob
    queue_as :assistant

    def perform(plan_id)
      plan = ExecutionPlan.find(plan_id)
      PlanExecutor.new(plan).run
    end
  end
end
```

Tenant context (`Apartment::ActiveJob`) and `Current` attributes (`CurrentAttributesForActiveJob`) are restored automatically by the base job infrastructure — same as `ChatAskJob`.

### 6.5 `Assistant::PlanExecutor`

The core execution engine.

```ruby
# app/domains/assistant/ai_agents/assistant/plan_executor.rb
module Assistant
  class PlanExecutor
    DOMAIN_TOOL_MAP = {
      "customer"       => Customer::SubAgentTool,
      "provider"       => Provider::SubAgentTool,
      "calendar"       => Calendar::SubAgentTool,
      "commerce"       => Commerce::SubAgentTool,
      "conversational" => Assistant::ConversationalSubAgentTool
    }.freeze

    def initialize(plan)
      @plan = plan
      @chat = plan.chat
    end

    def run
      @plan.running!

      loop do
        runnable = @plan.next_runnable_steps
        break if runnable.empty?

        runnable.each do |step|
          execute_step(step)
          return if @plan.paused? # stop if a step failed
        end

        @plan.reload
        break if @plan.all_completed?
      end

      synthesize_and_broadcast if @plan.reload.all_completed?
    rescue => e
      @plan.failed!
      @chat.add_message(
        role: :assistant,
        content: "An unexpected error stopped your workflow: #{e.message}. Please try again."
      )
    end

    private

    def execute_step(step)
      @plan.mark_step!(step["id"], status: :running)
      broadcast_progress(step, :running, "Working on #{step["intent"]}...")

      tool_class = DOMAIN_TOOL_MAP.fetch(step["domain"])
      tool       = tool_class.new(chat: @chat)
      response   = tool.execute(query: step["query"], query_state: "initialise")

      parsed = JSON.parse(response.is_a?(RubyLLM::Tool::Halt) ? response.content : response) rescue {}
      message = parsed["message"].presence || response.to_s

      @plan.mark_step!(step["id"], status: :completed, result: response.to_s)
      broadcast_progress(step, :completed, message)
    rescue => e
      @plan.mark_step!(step["id"], status: :failed, error: e.message)
      pause_and_notify(step, e.message)
    end

    def pause_and_notify(step, error_message)
      @plan.paused!
      completed = @plan.steps.count { |s| s["status"] == "completed" }
      total     = @plan.steps.size
      failed_n  = @plan.steps.index { |s| s["id"] == step["id"] }.to_i + 1

      content = <<~MSG.strip
        Step #{failed_n} (#{step["domain"]} — #{step["intent"]}) failed: #{error_message}

        Progress: #{completed}/#{total} steps completed.

        Reply **retry** to continue from step #{failed_n}, or **cancel** to stop.
      MSG

      @chat.add_message(role: :assistant, content:)
    end

    def synthesize_and_broadcast
      @plan.completed!

      results  = @plan.steps.map.with_index(1) do |s, i|
        "Step #{i} (#{s["intent"]}): #{extract_message(s["result"])}"
      end

      last_toon = @plan.steps.reverse.lazy.filter_map do |s|
        next unless s["result"]
        parsed = JSON.parse(s["result"]) rescue {}
        parsed.dig("data", "toon")
      end.first

      content = results.join("\n")
      content += "\n\n#{last_toon}" if last_toon.present?

      @chat.add_message(role: :assistant, content:)
    end

    def extract_message(result_json)
      return result_json.to_s if result_json.blank?
      parsed = JSON.parse(result_json) rescue {}
      parsed["message"].presence || result_json.to_s
    end

    def broadcast_progress(step, status, message)
      ChatChannel.broadcast_to(
        @chat.account,
        {
          thinking:      false,
          step_progress: {
            step_id: step["id"],
            domain:  step["domain"],
            intent:  step["intent"],
            status:  status.to_s,
            message:
          }
        }
      )
    end
  end
end
```

### 6.6 `Assistant::RetryPlanTool`

Handles the user replying "retry" or "continue" when a plan is paused.

```ruby
# app/domains/assistant/ai_agents/assistant/retry_plan_tool.rb
module Assistant
  class RetryPlanTool < BaseTool
    description "Resume a paused multi-step plan. Use when the user says 'retry', 'continue', or " \
                "'resume' and there is a paused execution plan for this conversation."

    param :query, desc: "User's retry or cancel instruction", required: true

    def execute(query:)
      plan = ExecutionPlan.where(chat: @chat, status: :paused).order(:created_at).last

      unless plan
        @chat.add_message(role: :assistant, content: "No paused plan found for this conversation.")
        return halt({ status: :done, message: "No paused plan." }.to_json)
      end

      if query.downcase.include?("cancel")
        plan.failed!
        message = "Workflow cancelled. #{plan.completed_step_count}/#{plan.steps.size} steps had completed."
        @chat.add_message(role: :assistant, content: message)
        return halt({ status: :done, message: }.to_json)
      end

      # Reset failed step(s) to pending
      updated = plan.steps.map do |s|
        s["status"] == "failed" ? s.merge("status" => "pending", "error" => nil) : s
      end
      plan.update!(steps: updated, status: :pending)
      PlanExecutorJob.perform_later(plan.id)

      message = "Retrying from the failed step. I'll update you as each step completes."
      @chat.add_message(role: :assistant, content: message)
      halt({ status: :done, message: }.to_json)
    rescue => e
      halt({ status: :unfullfilled, message: "Retry error: #{e.message}" }.to_json)
    end
  end
end
```

---

## 7. `ChatAI` System Prompt Changes

Two new routing rules are added to `ChatAI`'s `PROMPT` constant, inserted **before** existing domain routing rules:

**Rule 0 — Planner routing:**
```
RULE 0 — MULTI-DOMAIN PLANNING (highest priority):
If the user request requires 3 or more independent sub-agent operations across different domains,
or a conditional multi-domain sequence that cannot be expressed as the existing queue-by-name
workflow (Customer → Calendar), call the `planner` tool.
Pass the user's full original message as the query.
Do NOT call any domain sub-agent directly for such requests.

Examples that MUST use the planner:
- "Register John Doe, queue him with Dr. Reyes, and bill him for the consultation"
  → 3 domains (customer, calendar, commerce) → call planner
- "Create a provider profile for Dr. Ana Cruz, then set up her queue"
  → 2 domains but provider setup must precede calendar → acceptable for planner
```

**Rule 0b — Retry routing:**
```
RULE 0b — PAUSED PLAN RESUMPTION:
If the user says "retry", "continue", "resume", or "cancel" and there is context suggesting
a previously paused multi-step workflow, call the `retry_plan` tool.
Pass the user's message as the query.
```

---

## 8. Tenant and Context Propagation

`PlanExecutorJob` must restore the correct Apartment tenant and `Current` attributes before running any sub-agent code. The existing `ApplicationJob` infrastructure handles this:

- `CurrentAttributesForActiveJob` — serializes `Current.account`, `Current.organization`, etc. into the job payload and restores them on `perform`.
- `Apartment::ActiveJob` middleware — switches the PostgreSQL schema to the correct tenant before `perform`.

**Guard in `PlanExecutor#run`:**

```ruby
def run
  expected_schema = @plan.account.tenant_name
  actual_schema   = Apartment::Tenant.current
  if expected_schema != actual_schema
    raise "Tenant mismatch: expected #{expected_schema}, got #{actual_schema}"
  end
  # ...
end
```

---

## 9. Commerce Step Constraint

The `Commerce::SubAgentTool` is **always terminal** — it manages checkout for orders already in `checking_out` status and its operations cannot be undone. The plan layer enforces this at two points:

**PlanBuilder validation (before save):**
```ruby
commerce_step_ids = steps.select { |s| s["domain"] == "commerce" }.map { |s| s["id"] }
steps.each do |s|
  if (s["dependencies"] & commerce_step_ids).any?
    raise CommerceTerminalViolation, "A step cannot depend on a commerce step"
  end
end
```

**PlanExecutor DOMAIN_TOOL_MAP order:** Commerce steps are always last in the dependency graph. The executor does not enforce ordering beyond the dependency resolution, trusting `PlanBuilder` to have validated this.

---

## 10. Testing Plan

### 10.1 Unit Tests

**`spec/domains/assistant/models/assistant/execution_plan_spec.rb`**
- `next_runnable_steps` returns only steps whose dependencies are all completed
- `next_runnable_steps` returns nothing when all pending steps have incomplete dependencies
- `mark_step!` updates the correct step's status and result without mutating other steps
- `all_completed?` returns true only when every step is completed or skipped
- Status enum transitions

**`spec/domains/assistant/ai_agents/assistant/plan_builder_spec.rb`**
- Builds a valid plan from a 3-domain user message (VCR cassette)
- Raises `InvalidPlanError` when LLM returns an unknown domain
- Raises `CommerceTerminalViolation` when a step depends on a commerce step
- Saves plan with `pending` status and correct step count

### 10.2 Integration Tests

**`spec/domains/assistant/ai_agents/assistant/plan_executor_spec.rb`**
- Executes all steps in dependency order, marks plan `completed`, injects synthesis message
- Broadcasts `step_progress` after each step
- Pauses plan and injects failure message when a step raises
- Resumes from failed step when `RetryPlanTool` resets it to `pending`
- Raises on tenant mismatch

**`spec/domains/assistant/ai_agents/assistant/planner_tool_spec.rb`**
- Calls `PlanBuilder`, enqueues `PlanExecutorJob`, injects progress message, halts
- Halts with `unfullfilled` when `PlanBuilder` raises

### 10.3 LLM Chat Integration Test

**`spec/ai_agents/assistant/chat_ai/plan_execute_spec.rb`** (tagged `type: :llm_chat`)
- Full VCR cassette: user sends 3-domain request → `ChatAI` calls `PlannerTool` → plan created → executor runs → synthesis message broadcast
- Verify: no domain sub-agent tool called directly by `ChatAI` (only `PlannerTool` called)
- Verify: `ExecutionPlan` record exists with `status: :completed` after run

---

## 11. Implementation Task List

### Phase 1 — Foundation

| # | Task | File(s) | Deliverable |
|---|---|---|---|
| 1.1 | Migration: `assistant_execution_plans` | `db/migrate/` | Table + indexes, `schema.rb` updated |
| 1.2 | `Assistant::ExecutionPlan` AR model | `app/domains/assistant/models/assistant/execution_plan.rb` | Model with enum, step traversal helpers |
| 1.3 | `Assistant::PlanSchema` | `app/domains/assistant/ai_agents/assistant/plan_schema.rb` | `RubyLLM::Schema` class |
| 1.4 | `Assistant::PlanBuilder` service | `app/domains/assistant/ai_agents/assistant/plan_builder.rb` | Service + validation + error classes |
| 1.5 | `Assistant::PlannerTool` | `app/domains/assistant/ai_agents/assistant/planner_tool.rb` | Tool file |
| 1.6 | Register `PlannerTool` + prompt rule 0 in `ChatAI` | `app/domains/assistant/ai_agents/assistant/chat_ai.rb` | Tool registration + prompt additions only |

### Phase 2 — Execution Engine

| # | Task | File(s) | Deliverable |
|---|---|---|---|
| 2.1 | `Assistant::PlanExecutorJob` | `app/domains/assistant/jobs/assistant/plan_executor_job.rb` | Job file |
| 2.2 | `Assistant::PlanExecutor` — step traversal + dispatch | `app/domains/assistant/ai_agents/assistant/plan_executor.rb` | `DOMAIN_TOOL_MAP`, dependency traversal, `execute_step` |
| 2.3 | Per-step progress broadcasts | (inside `PlanExecutor`) | `broadcast_progress` method wired into `execute_step` |
| 2.4 | Result synthesis | (inside `PlanExecutor`) | `synthesize_and_broadcast` method, plan marked `completed` |

### Phase 3 — Integration and Resilience

| # | Task | File(s) | Deliverable |
|---|---|---|---|
| 3.1 | Tenant context guard | (inside `PlanExecutor#run`) | Guard raise on tenant mismatch |
| 3.2 | Pause-and-notify on step failure | (inside `PlanExecutor`) | `pause_and_notify` method + `:assistant` message inject |
| 3.3 | `Assistant::RetryPlanTool` | `app/domains/assistant/ai_agents/assistant/retry_plan_tool.rb` | Tool file |
| 3.4 | Register `RetryPlanTool` + prompt rule 0b in `ChatAI` | `app/domains/assistant/ai_agents/assistant/chat_ai.rb` | Tool registration + prompt addition |
| 3.5 | Commerce terminal validation in `PlanBuilder` | (inside `PlanBuilder`) | `CommerceTerminalViolation` guard |

### Phase 4 — Observability and Tests

| # | Task | File(s) | Deliverable |
|---|---|---|---|
| 4.1 | `after_commit` audit log on `ExecutionPlan` | (inside `ExecutionPlan` model) | Structured `Rails.logger.info` on status change |
| 4.2 | `Chat#execution_plan_summary` debug helper | `app/domains/assistant/models/assistant/chat.rb` | Model method returning plan status + step results |
| 4.3 | Unit specs: `ExecutionPlan` model | `spec/domains/assistant/models/assistant/execution_plan_spec.rb` | Step traversal, enum transition coverage |
| 4.4 | Unit specs: `PlanBuilder` | `spec/domains/assistant/ai_agents/assistant/plan_builder_spec.rb` | Valid plan, domain validation, commerce guard |
| 4.5 | Integration specs: `PlanExecutor` | `spec/domains/assistant/ai_agents/assistant/plan_executor_spec.rb` | Happy path, failure+pause, retry resumption |
| 4.6 | LLM chat integration test | `spec/ai_agents/assistant/chat_ai/plan_execute_spec.rb` | VCR cassette, end-to-end 3-domain workflow |

---

## 12. Open Questions

1. **Frontend step_progress display** — the broadcast payload `{ step_progress: { step_id, domain, intent, status, message } }` is defined but the frontend has no handler yet. Should the frontend show a step-by-step timeline, or just intermediate text messages? This determines whether the `step_progress` payload needs to be richer.

2. **Parallel step execution** — the current design is sequential to avoid `@chat` state contention between sub-agents. When `mistral-small-latest` is replaced with a model that supports independent sub-agent instances, parallel execution should be revisited.

3. **Plan TTL / cleanup** — `ExecutionPlan` records accumulate. Should completed/failed plans be pruned after N days? Suggest adding this to `Conversation::RecordArchiveJob` scope.

4. **PlanBuilder model** — `PlanBuilder` uses `mistral-small-latest` for plan generation. A more capable model (e.g. `mistral-medium` or `claude-haiku`) may produce better structured plans, especially for ambiguous requests. This is a configuration decision to revisit after initial rollout.

5. **Max steps limit** — no guard currently prevents a malformed plan with 20 steps. A `MAX_STEPS = 6` constant in `PlanBuilder` should be added to prevent abuse.
