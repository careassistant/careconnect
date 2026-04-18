# Plan-Execute Multi-Agent Orchestration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a Plan-Execute layer to `Assistant::ChatAI` that intercepts complex multi-domain requests, generates a structured execution plan, persists it, and runs it step-by-step in the background with checkpointing and live progress broadcasts.

**Architecture:** `PlannerTool` (registered first in `ChatAI`) intercepts 3+ domain requests and calls `PlanBuilder` (single non-persisted LLM call → validated step list → `ExecutionPlan` AR record). `PlanExecutorJob` runs `PlanExecutor` in the background, which dispatches each step to the correct `SubAgentTool`, broadcasts per-step progress via `ChatChannel`, and injects a synthesis `Assistant::Message` on completion. A paused plan can be resumed via `RetryPlanTool`.

**Tech Stack:** Rails 7 (ActiveRecord, GoodJob), ruby_llm, Apartment multi-tenancy, ActionCable broadcasts, RSpec + FactoryBot.

---

## File Map

| Action | Path | Responsibility |
|---|---|---|
| Create | `db/migrate/20260413000001_create_assistant_execution_plans.rb` | Table + indexes |
| Create | `app/domains/assistant/models/assistant/execution_plan.rb` | AR model, enum, step helpers |
| Modify | `app/domains/assistant/models/assistant.rb` | Register `ExecutionPlan` eager load |
| Create | `app/domains/assistant/ai_agents/assistant/plan_schema.rb` | `RubyLLM::Schema` for structured plan output |
| Create | `app/domains/assistant/ai_agents/assistant/plan_builder.rb` | One-shot LLM call → validated step list → `ExecutionPlan` |
| Create | `app/domains/assistant/ai_agents/assistant/planner_tool.rb` | `BaseTool` — calls `PlanBuilder`, enqueues job, halts |
| Create | `app/domains/assistant/jobs/assistant/plan_executor_job.rb` | GoodJob job — finds plan, calls `PlanExecutor` |
| Create | `app/domains/assistant/ai_agents/assistant/plan_executor.rb` | Step traversal, SubAgentTool dispatch, broadcasts, synthesis, pause |
| Create | `app/domains/assistant/ai_agents/assistant/retry_plan_tool.rb` | `BaseTool` — resumes paused plan or cancels it |
| Modify | `app/domains/assistant/ai_agents/assistant/chat_ai.rb` | Register `PlannerTool` + `RetryPlanTool`, add routing rules 0 and 0b |
| Create | `spec/domains/assistant/models/assistant/execution_plan_spec.rb` | Model unit tests |
| Create | `spec/domains/assistant/ai_agents/assistant/plan_builder_spec.rb` | Builder validation tests (stub LLM) |
| Create | `spec/domains/assistant/ai_agents/assistant/plan_executor_spec.rb` | Executor integration tests (stub SubAgentTools) |
| Create | `spec/domains/assistant/ai_agents/assistant/planner_tool_spec.rb` | PlannerTool unit tests |
| Create | `spec/domains/assistant/ai_agents/assistant/retry_plan_tool_spec.rb` | RetryPlanTool unit tests |

---

## Task 1: Migration and ExecutionPlan AR Model

**Files:**
- Create: `db/migrate/20260413000001_create_assistant_execution_plans.rb`
- Create: `app/domains/assistant/models/assistant/execution_plan.rb`
- Modify: `app/domains/assistant/models/assistant.rb`

- [ ] **Step 1.1: Write the failing model spec (structure only)**

```ruby
# spec/domains/assistant/models/assistant/execution_plan_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ExecutionPlan, type: :model do
  let!(:account) { create(:account) }
  let(:chat) { Assistant::ChatAI.find_or_create_by!(account: account) }

  def build_plan(steps: [])
    described_class.new(chat: chat, account: account, status: :pending, steps: steps)
  end

  it "is valid with required attributes" do
    expect(build_plan).to be_valid
  end

  it "requires chat" do
    plan = described_class.new(account: account, status: :pending, steps: [])
    expect(plan).not_to be_valid
  end
end
```

- [ ] **Step 1.2: Run spec — expect NameError (class not defined)**

```bash
bundle exec rspec spec/domains/assistant/models/assistant/execution_plan_spec.rb
```

Expected: `NameError: uninitialized constant Assistant::ExecutionPlan`

- [ ] **Step 1.3: Create the migration**

```ruby
# db/migrate/20260413000001_create_assistant_execution_plans.rb
# frozen_string_literal: true

class CreateAssistantExecutionPlans < ActiveRecord::Migration[7.2]
  def change
    create_table :assistant_execution_plans do |t|
      t.references :chat,    null: false, foreign_key: { to_table: :assistant_chats }
      t.references :account, null: false, foreign_key: true
      t.integer    :status,  null: false, default: 0
      t.jsonb      :steps,   null: false, default: []
      t.timestamps
    end

    add_index :assistant_execution_plans, :status
    add_index :assistant_execution_plans, [:chat_id, :status]
  end
end
```

- [ ] **Step 1.4: Run the migration**

```bash
bundle exec rails db:migrate
RAILS_ENV=test bundle exec rails db:schema:load
```

- [ ] **Step 1.5: Create the model**

```ruby
# app/domains/assistant/models/assistant/execution_plan.rb
# frozen_string_literal: true

module Assistant
  class ExecutionPlan < ApplicationRecord
    belongs_to :chat,    class_name: "Assistant::Chat"
    belongs_to :account

    enum :status, { pending: 0, running: 1, paused: 2, completed: 3, failed: 4 }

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

- [ ] **Step 1.6: Register in module file**

```ruby
# app/domains/assistant/models/assistant.rb
module Assistant
  def self.table_name_prefix
    "assistant_"
  end
end
```

No change needed — Rails autoloads `ExecutionPlan` via Zeitwerk. Verify autoload works in step 1.7.

- [ ] **Step 1.7: Run spec — expect it to pass**

```bash
bundle exec rspec spec/domains/assistant/models/assistant/execution_plan_spec.rb
```

Expected: 2 examples, 0 failures

- [ ] **Step 1.8: Commit**

```bash
git add db/migrate/20260413000001_create_assistant_execution_plans.rb \
        app/domains/assistant/models/assistant/execution_plan.rb \
        db/schema.rb \
        spec/domains/assistant/models/assistant/execution_plan_spec.rb
git commit -m "feat: add Assistant::ExecutionPlan model and migration"
```

---

## Task 2: ExecutionPlan Step Helper Specs

**Files:**
- Modify: `spec/domains/assistant/models/assistant/execution_plan_spec.rb`

- [ ] **Step 2.1: Expand spec with step helper tests**

Replace the spec file contents with:

```ruby
# spec/domains/assistant/models/assistant/execution_plan_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ExecutionPlan, type: :model do
  let!(:account) { create(:account) }
  let(:chat)     { Assistant::ChatAI.find_or_create_by!(account: account) }

  let(:steps) do
    [
      { "id" => "step_1", "domain" => "customer", "intent" => "create patient",
        "query" => "Create patient Maria", "dependencies" => [], "status" => "pending",
        "result" => nil, "error" => nil },
      { "id" => "step_2", "domain" => "calendar", "intent" => "queue patient",
        "query" => "Queue C-ABC with Dr Reyes", "dependencies" => ["step_1"],
        "status" => "pending", "result" => nil, "error" => nil },
      { "id" => "step_3", "domain" => "commerce", "intent" => "checkout",
        "query" => "Finalize ORD-2026-0001", "dependencies" => [],
        "status" => "pending", "result" => nil, "error" => nil }
    ]
  end

  def create_plan(overrides = {})
    described_class.create!(
      chat: chat, account: account, status: :pending,
      steps: steps, **overrides
    )
  end

  describe "#next_runnable_steps" do
    it "returns steps with no dependencies when all are pending" do
      plan = create_plan
      runnable = plan.next_runnable_steps
      expect(runnable.map { |s| s["id"] }).to contain_exactly("step_1", "step_3")
    end

    it "returns step_2 once step_1 is completed" do
      updated = steps.map do |s|
        s["id"] == "step_1" ? s.merge("status" => "completed") : s
      end
      plan = create_plan(steps: updated)
      runnable = plan.next_runnable_steps
      expect(runnable.map { |s| s["id"] }).to contain_exactly("step_2", "step_3")
    end

    it "returns empty when all pending steps have incomplete dependencies" do
      updated = steps.map { |s| s.merge("status" => "running") }
      plan    = create_plan(steps: updated)
      expect(plan.next_runnable_steps).to be_empty
    end
  end

  describe "#mark_step!" do
    it "updates the target step status" do
      plan = create_plan
      plan.mark_step!("step_1", status: :completed, result: '{"status":"done"}')
      plan.reload
      expect(plan.step_by_id("step_1")["status"]).to eq("completed")
    end

    it "does not mutate other steps" do
      plan = create_plan
      plan.mark_step!("step_1", status: :completed)
      plan.reload
      expect(plan.step_by_id("step_2")["status"]).to eq("pending")
    end

    it "stores result and error" do
      plan = create_plan
      plan.mark_step!("step_1", status: :failed, error: "timeout")
      plan.reload
      expect(plan.step_by_id("step_1")["error"]).to eq("timeout")
    end
  end

  describe "#all_completed?" do
    it "returns false when any step is pending" do
      expect(create_plan).not_to be_all_completed
    end

    it "returns true when all steps are completed or skipped" do
      finished = steps.map { |s| s.merge("status" => "completed") }
      expect(create_plan(steps: finished)).to be_all_completed
    end

    it "returns true when steps are a mix of completed and skipped" do
      mixed = steps.each_with_index.map do |s, i|
        s.merge("status" => i.even? ? "completed" : "skipped")
      end
      expect(create_plan(steps: mixed)).to be_all_completed
    end
  end

  describe "#completed_step_count" do
    it "counts only completed steps" do
      mixed = steps.each_with_index.map do |s, i|
        s.merge("status" => i == 0 ? "completed" : "pending")
      end
      expect(create_plan(steps: mixed).completed_step_count).to eq(1)
    end
  end

  describe "status enum" do
    it "transitions through lifecycle statuses" do
      plan = create_plan
      plan.running!
      expect(plan).to be_running
      plan.paused!
      expect(plan).to be_paused
      plan.completed!
      expect(plan).to be_completed
    end
  end
end
```

- [ ] **Step 2.2: Run and confirm all pass**

```bash
bundle exec rspec spec/domains/assistant/models/assistant/execution_plan_spec.rb
```

Expected: 11 examples, 0 failures

- [ ] **Step 2.3: Commit**

```bash
git add spec/domains/assistant/models/assistant/execution_plan_spec.rb
git commit -m "test: expand ExecutionPlan step helper specs"
```

---

## Task 3: PlanSchema

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/plan_schema.rb`

- [ ] **Step 3.1: Create the schema**

```ruby
# app/domains/assistant/ai_agents/assistant/plan_schema.rb
# frozen_string_literal: true

module Assistant
  class PlanSchema < RubyLLM::Schema
    array :steps do
      string :id,           description: "Unique step identifier, e.g. step_1, step_2"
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

- [ ] **Step 3.2: Verify it loads without error**

```bash
bundle exec rails runner "puts Assistant::PlanSchema"
```

Expected: `Assistant::PlanSchema`

- [ ] **Step 3.3: Commit**

```bash
git add app/domains/assistant/ai_agents/assistant/plan_schema.rb
git commit -m "feat: add Assistant::PlanSchema for structured plan output"
```

---

## Task 4: PlanBuilder Service

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/plan_builder.rb`
- Create: `spec/domains/assistant/ai_agents/assistant/plan_builder_spec.rb`

- [ ] **Step 4.1: Write the failing spec**

```ruby
# spec/domains/assistant/ai_agents/assistant/plan_builder_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::PlanBuilder do
  let!(:account) { create(:account) }
  let(:chat)     { Assistant::ChatAI.find_or_create_by!(account: account) }
  let(:message)  { "Register Maria Santos, queue her with Dr. Reyes, and bill her for the consultation" }

  let(:valid_steps) do
    [
      { "id" => "step_1", "domain" => "customer", "intent" => "create patient",
        "query" => "Create patient Maria Santos", "dependencies" => [] },
      { "id" => "step_2", "domain" => "calendar", "intent" => "queue patient",
        "query" => "Queue C-XXX with Dr. Reyes", "dependencies" => ["step_1"] },
      { "id" => "step_3", "domain" => "commerce", "intent" => "checkout",
        "query" => "Finalize ORD-2026-0001", "dependencies" => [] }
    ]
  end

  # Stub the LLM call — we test validation logic, not LLM output
  def stub_llm(steps)
    llm_double = instance_double(RubyLLM::Chat)
    allow(RubyLLM).to receive(:chat).and_return(llm_double)
    allow(llm_double).to receive(:with_schema).and_return(llm_double)
    response = double("response", content: { "steps" => steps }.to_json)
    allow(llm_double).to receive(:ask).and_return(response)
  end

  subject(:builder) { described_class.new(chat: chat, user_message: message) }

  describe "#call" do
    context "with a valid multi-domain plan" do
      before { stub_llm(valid_steps) }

      it "creates an ExecutionPlan with pending status" do
        plan = builder.call
        expect(plan).to be_a(Assistant::ExecutionPlan)
        expect(plan).to be_pending
      end

      it "persists the correct number of steps" do
        plan = builder.call
        expect(plan.steps.size).to eq(3)
      end

      it "adds pending status and nil result/error to each step" do
        plan = builder.call
        plan.steps.each do |s|
          expect(s["status"]).to eq("pending")
          expect(s["result"]).to be_nil
          expect(s["error"]).to be_nil
        end
      end

      it "associates the plan with the given chat and account" do
        plan = builder.call
        expect(plan.chat).to eq(chat)
        expect(plan.account).to eq(account)
      end
    end

    context "with an unknown domain" do
      let(:bad_steps) { [valid_steps[0].merge("domain" => "billing")] }

      before { stub_llm(bad_steps) }

      it "raises InvalidPlanError" do
        expect { builder.call }.to raise_error(
          Assistant::PlanBuilder::InvalidPlanError, /billing/
        )
      end
    end

    context "when a step depends on a commerce step" do
      let(:violating_steps) do
        [
          { "id" => "step_1", "domain" => "commerce", "intent" => "checkout",
            "query" => "Finalize ORD-2026-0001", "dependencies" => [] },
          { "id" => "step_2", "domain" => "calendar", "intent" => "queue",
            "query" => "Queue patient", "dependencies" => ["step_1"] }
        ]
      end

      before { stub_llm(violating_steps) }

      it "raises CommerceTerminalViolation" do
        expect { builder.call }.to raise_error(
          Assistant::PlanBuilder::CommerceTerminalViolation
        )
      end
    end
  end
end
```

- [ ] **Step 4.2: Run spec — expect NameError**

```bash
bundle exec rspec spec/domains/assistant/ai_agents/assistant/plan_builder_spec.rb
```

Expected: `NameError: uninitialized constant Assistant::PlanBuilder`

- [ ] **Step 4.3: Create PlanBuilder**

```ruby
# app/domains/assistant/ai_agents/assistant/plan_builder.rb
# frozen_string_literal: true

module Assistant
  class PlanBuilder
    VALID_DOMAINS = %w[customer provider calendar commerce conversational].freeze

    DOMAIN_CAPABILITIES = {
      "customer"       => Customer::ChatAgent::CAPABILITIES,
      "provider"       => Provider::ChatAgent::CAPABILITIES,
      "calendar"       => Calendar::ChatAgent::CAPABILITIES,
      "commerce"       => Commerce::ChatAgent::CAPABILITIES,
      "conversational" => ConversationalAgent::CAPABILITIES
    }.freeze

    class InvalidPlanError           < StandardError; end
    class CommerceTerminalViolation  < StandardError; end

    def initialize(chat:, user_message:)
      @chat         = chat
      @user_message = user_message
    end

    def call
      raw      = query_llm
      parsed   = parse(raw)
      validate!(parsed)
      ExecutionPlan.create!(
        chat:    @chat,
        account: @chat.account,
        status:  :pending,
        steps:   normalize(parsed)
      )
    end

    private

    def query_llm
      llm = RubyLLM.chat(
        model:               "mistral-small-latest",
        provider:            :mistral,
        assume_model_exists: true
      )
      llm.with_schema(PlanSchema).ask(planning_prompt).content
    end

    def planning_prompt
      capabilities = DOMAIN_CAPABILITIES.map do |domain, caps|
        "- #{domain}: #{caps.join("; ")}"
      end.join("\n")

      <<~PROMPT
        You are a workflow planner. Break the following user request into an ordered list
        of sub-agent steps. Each step targets exactly one domain.

        Available domains and capabilities:
        #{capabilities}

        Rules:
        - commerce steps are always terminal: no other step may declare a dependency on them.
        - Use step ids like step_1, step_2, etc.
        - dependencies is an array of step ids that must complete before this step runs.
        - An empty dependencies array means the step can run immediately.

        User request: #{@user_message}
      PROMPT
    end

    def parse(raw)
      parsed = raw.is_a?(String) ? JSON.parse(raw) : raw
      parsed["steps"] || parsed
    rescue JSON::ParserError => e
      raise InvalidPlanError, "LLM returned unparseable JSON: #{e.message}"
    end

    def validate!(steps)
      steps.each do |step|
        unless VALID_DOMAINS.include?(step["domain"])
          raise InvalidPlanError, "Unknown domain '#{step["domain"]}' in step #{step["id"]}"
        end
      end

      commerce_ids = steps.select { |s| s["domain"] == "commerce" }.map { |s| s["id"] }
      steps.each do |s|
        if (s["dependencies"].to_a & commerce_ids).any?
          raise CommerceTerminalViolation,
                "Step #{s["id"]} depends on a commerce step — commerce must be terminal"
        end
      end
    end

    def normalize(steps)
      steps.map do |s|
        s.merge(
          "status"       => "pending",
          "result"       => nil,
          "error"        => nil,
          "dependencies" => s["dependencies"].to_a
        )
      end
    end
  end
end
```

- [ ] **Step 4.4: Run spec — expect it to pass**

```bash
bundle exec rspec spec/domains/assistant/ai_agents/assistant/plan_builder_spec.rb
```

Expected: 7 examples, 0 failures

- [ ] **Step 4.5: Commit**

```bash
git add app/domains/assistant/ai_agents/assistant/plan_builder.rb \
        spec/domains/assistant/ai_agents/assistant/plan_builder_spec.rb
git commit -m "feat: add Assistant::PlanBuilder with domain and commerce validation"
```

---

## Task 5: PlannerTool

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/planner_tool.rb`
- Create: `spec/domains/assistant/ai_agents/assistant/planner_tool_spec.rb`

- [ ] **Step 5.1: Write the failing spec**

```ruby
# spec/domains/assistant/ai_agents/assistant/planner_tool_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::PlannerTool do
  let!(:account) { create(:account) }
  let(:chat)     { Assistant::ChatAI.find_or_create_by!(account: account) }
  let(:tool)     { described_class.new(chat: chat) }
  let(:query)    { "Register Maria, queue her with Dr. Reyes, and bill her" }

  let(:fake_steps) do
    [
      { "id" => "step_1", "domain" => "customer", "intent" => "create",
        "query" => "Create Maria", "dependencies" => [], "status" => "pending",
        "result" => nil, "error" => nil }
    ]
  end

  let(:fake_plan) do
    Assistant::ExecutionPlan.create!(
      chat: chat, account: account, status: :pending, steps: fake_steps
    )
  end

  before do
    allow(Assistant::PlanBuilder).to receive(:new).and_return(
      instance_double(Assistant::PlanBuilder, call: fake_plan)
    )
    allow(Assistant::PlanExecutorJob).to receive(:perform_later)
  end

  describe "#execute" do
    it "calls PlanBuilder with the query" do
      expect(Assistant::PlanBuilder).to receive(:new)
        .with(chat: chat, user_message: query)
        .and_return(instance_double(Assistant::PlanBuilder, call: fake_plan))
      tool.execute(query: query)
    end

    it "enqueues PlanExecutorJob with the plan id" do
      expect(Assistant::PlanExecutorJob).to receive(:perform_later).with(fake_plan.id)
      tool.execute(query: query)
    end

    it "injects an assistant message confirming the plan" do
      expect { tool.execute(query: query) }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
    end

    it "returns a halt with status done" do
      result = tool.execute(query: query)
      parsed = JSON.parse(result.content)
      expect(parsed["status"]).to eq("done")
    end

    context "when PlanBuilder raises InvalidPlanError" do
      before do
        allow(Assistant::PlanBuilder).to receive(:new).and_return(
          instance_double(
            Assistant::PlanBuilder,
            call: (raise Assistant::PlanBuilder::InvalidPlanError, "bad domain")
          )
        )
      end

      it "returns a halt with status unfullfilled" do
        result = tool.execute(query: query)
        parsed = JSON.parse(result.content)
        expect(parsed["status"]).to eq("unfullfilled")
      end
    end
  end
end
```

- [ ] **Step 5.2: Run spec — expect NameError**

```bash
bundle exec rspec spec/domains/assistant/ai_agents/assistant/planner_tool_spec.rb
```

Expected: `NameError: uninitialized constant Assistant::PlannerTool`

- [ ] **Step 5.3: Create PlannerTool**

```ruby
# app/domains/assistant/ai_agents/assistant/planner_tool.rb
# frozen_string_literal: true

module Assistant
  class PlannerTool < BaseTool
    description "Multi-domain workflow planner. Use when the request requires 3 or more " \
                "independent sub-agent operations across different domains, or a conditional " \
                "multi-domain sequence that cannot be expressed as the existing " \
                "queue-by-name workflow (Customer → Calendar)."

    param :query, desc: "The user's full original request", required: true

    def execute(query:)
      plan = PlanBuilder.new(chat: @chat, user_message: query).call
      PlanExecutorJob.perform_later(plan.id)

      message = "Got it — I've broken your request into #{plan.steps.size} steps " \
                "and started working on them. I'll update you as each step completes."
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

- [ ] **Step 5.4: Run spec — expect it to pass**

```bash
bundle exec rspec spec/domains/assistant/ai_agents/assistant/planner_tool_spec.rb
```

Expected: 6 examples, 0 failures

- [ ] **Step 5.5: Commit**

```bash
git add app/domains/assistant/ai_agents/assistant/planner_tool.rb \
        spec/domains/assistant/ai_agents/assistant/planner_tool_spec.rb
git commit -m "feat: add Assistant::PlannerTool"
```

---

## Task 6: PlanExecutorJob

**Files:**
- Create: `app/domains/assistant/jobs/assistant/plan_executor_job.rb`

- [ ] **Step 6.1: Create the job**

```ruby
# app/domains/assistant/jobs/assistant/plan_executor_job.rb
# frozen_string_literal: true

module Assistant
  class PlanExecutorJob < BaseJob
    def perform(plan_id)
      plan = ExecutionPlan.find(plan_id)
      PlanExecutor.new(plan).run
    end
  end
end
```

- [ ] **Step 6.2: Verify it loads**

```bash
bundle exec rails runner "puts Assistant::PlanExecutorJob"
```

Expected: `Assistant::PlanExecutorJob`

- [ ] **Step 6.3: Commit**

```bash
git add app/domains/assistant/jobs/assistant/plan_executor_job.rb
git commit -m "feat: add Assistant::PlanExecutorJob"
```

---

## Task 7: PlanExecutor

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/plan_executor.rb`
- Create: `spec/domains/assistant/ai_agents/assistant/plan_executor_spec.rb`

- [ ] **Step 7.1: Write the failing spec**

```ruby
# spec/domains/assistant/ai_agents/assistant/plan_executor_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::PlanExecutor do
  let!(:account) { create(:account) }
  let(:chat)     { Assistant::ChatAI.find_or_create_by!(account: account) }

  let(:steps) do
    [
      { "id" => "step_1", "domain" => "customer", "intent" => "create patient",
        "query" => "Create patient Maria", "dependencies" => [],
        "status" => "pending", "result" => nil, "error" => nil },
      { "id" => "step_2", "domain" => "calendar", "intent" => "queue patient",
        "query" => "Queue C-ABC", "dependencies" => ["step_1"],
        "status" => "pending", "result" => nil, "error" => nil }
    ]
  end

  let(:plan) do
    Assistant::ExecutionPlan.create!(
      chat: chat, account: account, status: :pending, steps: steps
    )
  end

  # Stub a successful sub-agent response
  def stub_tool_success(tool_class, message: "done")
    halt = RubyLLM::Tool::Halt.new(content: { status: "done", message: message }.to_json)
    instance = instance_double(tool_class, execute: halt)
    allow(tool_class).to receive(:new).and_return(instance)
    instance
  end

  # Stub a failing sub-agent tool
  def stub_tool_error(tool_class, error: "timeout")
    instance = instance_double(tool_class)
    allow(tool_class).to receive(:new).and_return(instance)
    allow(instance).to receive(:execute).and_raise(StandardError, error)
    instance
  end

  before do
    # Prevent real ChatChannel broadcasts
    allow(Assistant::ChatChannel).to receive(:broadcast_to)
    Current.account      = account
    Current.organization = Organization.current
  end

  subject(:executor) { described_class.new(plan) }

  describe "#run — happy path" do
    before do
      stub_tool_success(Customer::SubAgentTool, message: "Patient created")
      stub_tool_success(Calendar::SubAgentTool, message: "Patient queued")
    end

    it "marks the plan as completed" do
      executor.run
      expect(plan.reload).to be_completed
    end

    it "marks all steps as completed" do
      executor.run
      plan.reload.steps.each do |s|
        expect(s["status"]).to eq("completed")
      end
    end

    it "injects a synthesis assistant message" do
      expect { executor.run }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
    end

    it "broadcasts step_progress for each step" do
      executor.run
      expect(Assistant::ChatChannel).to have_received(:broadcast_to)
        .with(account, hash_including(step_progress: hash_including(step_id: "step_1")))
      expect(Assistant::ChatChannel).to have_received(:broadcast_to)
        .with(account, hash_including(step_progress: hash_including(step_id: "step_2")))
    end
  end

  describe "#run — step failure" do
    before do
      stub_tool_success(Customer::SubAgentTool, message: "Patient created")
      stub_tool_error(Calendar::SubAgentTool, error: "Queue full")
    end

    it "pauses the plan" do
      executor.run
      expect(plan.reload).to be_paused
    end

    it "marks the failed step as failed" do
      executor.run
      expect(plan.reload.step_by_id("step_2")["status"]).to eq("failed")
    end

    it "stores the error on the failed step" do
      executor.run
      expect(plan.reload.step_by_id("step_2")["error"]).to eq("Queue full")
    end

    it "injects a pause message with retry instructions" do
      expect { executor.run }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
      message = chat.reload.assistant_messages.where(role: :assistant).last.content
      expect(message).to include("retry")
    end
  end

  describe "#run — tenant guard" do
    it "raises when tenant does not match account's organization" do
      allow(Apartment::Tenant).to receive(:current).and_return("wrong_tenant")
      expect { executor.run }.to raise_error(/[Tt]enant mismatch/)
    end
  end
end
```

- [ ] **Step 7.2: Run spec — expect NameError**

```bash
bundle exec rspec spec/domains/assistant/ai_agents/assistant/plan_executor_spec.rb
```

Expected: `NameError: uninitialized constant Assistant::PlanExecutor`

- [ ] **Step 7.3: Create PlanExecutor**

```ruby
# app/domains/assistant/ai_agents/assistant/plan_executor.rb
# frozen_string_literal: true

module Assistant
  class PlanExecutor
    DOMAIN_TOOL_MAP = {
      "customer"       => Customer::SubAgentTool,
      "provider"       => Provider::SubAgentTool,
      "calendar"       => Calendar::SubAgentTool,
      "commerce"       => Commerce::SubAgentTool,
      "conversational" => ConversationalSubAgentTool
    }.freeze

    def initialize(plan)
      @plan = plan
      @chat = plan.chat
    end

    def run
      guard_tenant!
      @plan.running!

      loop do
        runnable = @plan.next_runnable_steps
        break if runnable.empty?

        runnable.each do |step|
          execute_step(step)
          return if @plan.reload.paused?
        end

        @plan.reload
        break if @plan.all_completed?
      end

      synthesize_and_broadcast if @plan.reload.all_completed?
    rescue => e
      @plan.failed!
      @chat.add_message(
        role:    :assistant,
        content: "An unexpected error stopped your workflow: #{e.message}. Please try again."
      )
      raise
    end

    private

    def guard_tenant!
      expected = @plan.account.organizations.first&.tenant_name
      actual   = Apartment::Tenant.current
      return if expected.blank?

      raise "Tenant mismatch: expected #{expected}, got #{actual}" if expected != actual
    end

    def execute_step(step)
      @plan.mark_step!(step["id"], status: :running)
      broadcast_progress(step, :running, "Working on #{step["intent"]}...")

      tool_class = DOMAIN_TOOL_MAP.fetch(step["domain"])
      tool       = tool_class.new(chat: @chat)
      response   = tool.execute(query: step["query"], query_state: "initialise")

      content = response.is_a?(RubyLLM::Tool::Halt) ? response.content : response.to_s
      parsed  = JSON.parse(content) rescue {}
      message = parsed["message"].presence || content

      @plan.mark_step!(step["id"], status: :completed, result: content)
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

      results = @plan.steps.map.with_index(1) do |s, i|
        "Step #{i} (#{s["intent"]}): #{extract_message(s["result"])}"
      end

      last_toon = @plan.steps.reverse.lazy.filter_map do |s|
        next unless s["result"]

        parsed = JSON.parse(s["result"]) rescue {}
        parsed.dig("data", "toon")
      end.first

      content  = results.join("\n")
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

- [ ] **Step 7.4: Run spec — expect it to pass**

```bash
bundle exec rspec spec/domains/assistant/ai_agents/assistant/plan_executor_spec.rb
```

Expected: 9 examples, 0 failures

- [ ] **Step 7.5: Commit**

```bash
git add app/domains/assistant/ai_agents/assistant/plan_executor.rb \
        spec/domains/assistant/ai_agents/assistant/plan_executor_spec.rb
git commit -m "feat: add Assistant::PlanExecutor with step traversal, broadcasts, and pause"
```

---

## Task 8: RetryPlanTool

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/retry_plan_tool.rb`
- Create: `spec/domains/assistant/ai_agents/assistant/retry_plan_tool_spec.rb`

- [ ] **Step 8.1: Write the failing spec**

```ruby
# spec/domains/assistant/ai_agents/assistant/retry_plan_tool_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::RetryPlanTool do
  let!(:account) { create(:account) }
  let(:chat)     { Assistant::ChatAI.find_or_create_by!(account: account) }
  let(:tool)     { described_class.new(chat: chat) }

  let(:steps) do
    [
      { "id" => "step_1", "domain" => "customer", "intent" => "create",
        "query" => "Create Maria", "dependencies" => [],
        "status" => "completed", "result" => "{}", "error" => nil },
      { "id" => "step_2", "domain" => "calendar", "intent" => "queue",
        "query" => "Queue C-ABC", "dependencies" => ["step_1"],
        "status" => "failed", "result" => nil, "error" => "timeout" }
    ]
  end

  let!(:paused_plan) do
    Assistant::ExecutionPlan.create!(
      chat: chat, account: account, status: :paused, steps: steps
    )
  end

  before { allow(Assistant::PlanExecutorJob).to receive(:perform_later) }

  describe "#execute — retry" do
    it "resets failed steps to pending" do
      tool.execute(query: "retry")
      paused_plan.reload
      expect(paused_plan.step_by_id("step_2")["status"]).to eq("pending")
    end

    it "clears errors on retried steps" do
      tool.execute(query: "retry")
      paused_plan.reload
      expect(paused_plan.step_by_id("step_2")["error"]).to be_nil
    end

    it "enqueues PlanExecutorJob" do
      expect(Assistant::PlanExecutorJob).to receive(:perform_later).with(paused_plan.id)
      tool.execute(query: "retry")
    end

    it "injects a retry confirmation message" do
      expect { tool.execute(query: "retry") }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
    end

    it "returns a halt with status done" do
      result = tool.execute(query: "retry")
      expect(JSON.parse(result.content)["status"]).to eq("done")
    end
  end

  describe "#execute — cancel" do
    it "marks the plan as failed" do
      tool.execute(query: "cancel")
      expect(paused_plan.reload).to be_failed
    end

    it "does not enqueue a job" do
      expect(Assistant::PlanExecutorJob).not_to receive(:perform_later)
      tool.execute(query: "cancel")
    end

    it "injects a cancellation message" do
      expect { tool.execute(query: "cancel") }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
    end
  end

  describe "#execute — no paused plan" do
    before { paused_plan.update!(status: :completed) }

    it "injects a not-found message" do
      expect { tool.execute(query: "retry") }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
    end
  end
end
```

- [ ] **Step 8.2: Run spec — expect NameError**

```bash
bundle exec rspec spec/domains/assistant/ai_agents/assistant/retry_plan_tool_spec.rb
```

Expected: `NameError: uninitialized constant Assistant::RetryPlanTool`

- [ ] **Step 8.3: Create RetryPlanTool**

```ruby
# app/domains/assistant/ai_agents/assistant/retry_plan_tool.rb
# frozen_string_literal: true

module Assistant
  class RetryPlanTool < BaseTool
    description "Resume a paused multi-step plan. Use when the user says 'retry', 'continue', " \
                "or 'resume' and there is a paused execution plan for this conversation. " \
                "Also handles 'cancel' to abort a paused plan."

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

- [ ] **Step 8.4: Run spec — expect it to pass**

```bash
bundle exec rspec spec/domains/assistant/ai_agents/assistant/retry_plan_tool_spec.rb
```

Expected: 9 examples, 0 failures

- [ ] **Step 8.5: Commit**

```bash
git add app/domains/assistant/ai_agents/assistant/retry_plan_tool.rb \
        spec/domains/assistant/ai_agents/assistant/retry_plan_tool_spec.rb
git commit -m "feat: add Assistant::RetryPlanTool for paused plan resumption"
```

---

## Task 9: Wire PlannerTool + RetryPlanTool into ChatAI

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/chat_ai.rb`

- [ ] **Step 9.1: Register both tools and add routing rules**

Open `app/domains/assistant/ai_agents/assistant/chat_ai.rb`.

Replace the `tools do` block:

```ruby
tools do
  [
    PlannerTool.new(chat: chat),
    RetryPlanTool.new(chat: chat),
    ConversationalSubAgentTool.new(chat: chat),
    Provider::SubAgentTool.new(chat: chat),
    Customer::SubAgentTool.new(chat: chat),
    Calendar::SubAgentTool.new(chat: chat),
    Commerce::SubAgentTool.new(chat: chat)
  ]
end
```

Insert the two new routing rules at the **top** of the `instructions` block, before `"You are a workflow orchestrator..."`. Add them immediately after `<<~PROMPT`:

```
RULE 0 — MULTI-DOMAIN PLANNING (highest priority):
If the user request requires 3 or more independent sub-agent operations across different
domains, or a conditional multi-domain sequence that cannot be expressed as the existing
queue-by-name workflow (Customer → Calendar), call the `planner` tool.
Pass the user's full original message as the query.
Do NOT call any domain sub-agent directly for such requests.

Examples that MUST use the planner:
- "Register John Doe, queue him with Dr. Reyes, and bill him for the consultation"
  → 3 domains (customer, calendar, commerce) → call planner
- "Create a provider profile for Dr. Ana Cruz, then set up her queue"
  → 2 domains but provider must precede calendar → acceptable for planner

RULE 0b — PAUSED PLAN RESUMPTION:
If the user says "retry", "continue", "resume", or "cancel" and there is context suggesting
a previously paused multi-step workflow, call the `retry_plan` tool.
Pass the user's message as the query.

```

- [ ] **Step 9.2: Run the existing ChatAI spec to catch regressions**

```bash
bundle exec rspec spec/ai_agents/assistant/chat_ai_spec.rb
```

Expected: all existing examples pass

- [ ] **Step 9.3: Commit**

```bash
git add app/domains/assistant/ai_agents/assistant/chat_ai.rb
git commit -m "feat: register PlannerTool + RetryPlanTool in ChatAI with routing rules 0 and 0b"
```

---

## Task 10: Run Full Spec Suite and Fix Any Regressions

- [ ] **Step 10.1: Run all assistant domain specs**

```bash
bundle exec rspec spec/domains/assistant/ spec/ai_agents/assistant/
```

Expected: all pass

- [ ] **Step 10.2: Run the full suite**

```bash
bundle exec rspec
```

Fix any failures before proceeding.

- [ ] **Step 10.3: Commit any fixes**

```bash
git add -p
git commit -m "fix: address regressions after plan-execute wiring"
```

---

## Task 11: Update ARCHITECTURE.md

**Files:**
- Modify: `app/domains/assistant/ARCHITECTURE.md`

- [ ] **Step 11.1: Add Plan-Execute section**

Open `app/domains/assistant/ARCHITECTURE.md` and append a new section describing:
- `Assistant::ExecutionPlan` (AR model, table, step lifecycle)
- `PlanSchema` (structured output)
- `PlanBuilder` (one-shot LLM call, validation)
- `PlannerTool` (registers first in `ChatAI`, enqueues job)
- `PlanExecutorJob` + `PlanExecutor` (step traversal, `DOMAIN_TOOL_MAP`, broadcasts, synthesis)
- `RetryPlanTool` (paused plan resumption)
- Routing rules 0 and 0b

- [ ] **Step 11.2: Commit**

```bash
git add app/domains/assistant/ARCHITECTURE.md
git commit -m "docs: document Plan-Execute orchestration layer in assistant ARCHITECTURE.md"
```

---

## Self-Review Checklist

Spec coverage against PRD:

| PRD Section | Covered by Task |
|---|---|
| `assistant_execution_plans` table | Task 1 |
| `ExecutionPlan` model + helpers | Tasks 1–2 |
| `PlanSchema` | Task 3 |
| `PlanBuilder` + error classes | Task 4 |
| `PlannerTool` | Task 5 |
| `PlanExecutorJob` | Task 6 |
| `PlanExecutor` step traversal + broadcasts + synthesis + pause | Task 7 |
| `RetryPlanTool` | Task 8 |
| `ChatAI` tool registration + routing rules | Task 9 |
| Tenant guard in `PlanExecutor` | Task 7 (in `guard_tenant!`) |
| Commerce terminal constraint in `PlanBuilder` | Task 4 (in `validate!`) |
| Unit specs: `ExecutionPlan` | Task 2 |
| Unit specs: `PlanBuilder` | Task 4 |
| Integration specs: `PlanExecutor` | Task 7 |
| Unit specs: `PlannerTool` | Task 5 |
| Unit specs: `RetryPlanTool` | Task 8 |
| `ARCHITECTURE.md` update | Task 11 |

**Intentionally deferred (PRD marks as out-of-scope or separate task):**
- LLM chat integration test (VCR cassette, tagged `:llm_chat`) — depends on real cassette recording; add after initial rollout
- `Chat#execution_plan_summary` debug helper — low priority, add when debugging is needed
- `after_commit` audit log on `ExecutionPlan` — add in a separate observability pass
- Frontend `step_progress` display — separate frontend task per PRD §2
- Max steps guard (`MAX_STEPS = 6`) — add to `PlanBuilder#validate!` as a follow-up
