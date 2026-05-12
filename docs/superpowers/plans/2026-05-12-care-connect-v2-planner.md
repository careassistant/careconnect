# Care Connect v2 — Planner & Multi-Intent (Plan 4 of 4)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Land the Planner — the v2 layer that handles multi-intent messages by decomposing them into sequential single-intent tasks behind a single user confirmation. After Plan 4, the v2 architecture is functionally complete.

**Architecture:** Two new services (`PlannerDecomposer`, `Planner`) and two `advance_with_params` overrides. `Planner` persists plan state in `ai_session[:active_plan]`, runs tasks sequentially via existing agents' `advance_with_params` entry point, threads customer context forward between tasks, and provides a single plan-level confirmation gate. Router updates: resume `:active_plan` before `:active_agent` and dispatch `:multi` classifications to `Planner.plan`.

**Tech Stack:** Ruby 3.x · Rails 8 · `ruby_llm` · `RubyLLM::Schema` for structured plan output · existing v2 stack (`Router`, `SessionStore`, `Broadcaster`, `OutOfScope`, all 9 single-intent agents) · RSpec + VCR.

**Source spec:** `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md` (Section 7 — Planner)

**Plan boundary:** Plan 4 finishes Phase 6 of the spec. After Plan 4, all that remains is operational work (Phase 7 centroid retraining, Phase 8 production rollout, Phase 9 v1 sunset) — not implementation plans.

**Conventions** (carried from Plans 1-3):
- `with-rvm bin/rspec <path>`. RVM required.
- VCR cassettes recorded inline by subagent.
- No `git commit`; user reviews + commits.
- Each agent's action params contain model objects, not IDs.
- `NeedsClarification` for mid-resolution ambiguity.

---

## File Map

### New files

| Path | Responsibility |
|---|---|
| `app/domains/assistant/ai_agents/assistant/ai/planner_decomposer.rb` | LLM service: decompose multi-intent message into ordered task list with pre-extracted params |
| `app/domains/assistant/ai_agents/assistant/ai/planner.rb` | Plan envelope + sequential execution + single confirmation gate |

### Modified files

| Path | Change |
|---|---|
| `app/domains/assistant/ai_agents/assistant/ai/agents/find_customer_agent.rb` | Override `advance_with_params` — read-only, execute immediately, no confirm |
| `app/domains/assistant/ai_agents/assistant/ai/agents/finish_session_agent.rb` | Override `advance_with_params` — single-state, execute immediately |
| `app/domains/assistant/ai_agents/assistant/ai/router.rb` | Resume `active_plan` before `active_agent`; dispatch `:multi` → Planner.plan |

### New test files

| Path | Covers |
|---|---|
| `spec/ai_agents/assistant/ai/planner_decomposer_spec.rb` | LLM decomposition (VCR — recorded inline) |
| `spec/ai_agents/assistant/ai/planner_spec.rb` | Plan envelope, confirmation, sequencing, threading, cancellation |
| `spec/ai_agents/assistant/ai/feature/multi_intent_spec.rb` | End-to-end via ChatAskJob (VCR — recorded inline) |

Existing specs (`find_customer_agent_spec.rb`, `finish_session_agent_spec.rb`, `router_spec.rb`) get appended to.

---

## Resolved API contracts

- `Assistant::BaseAgent#advance_with_params(params)` exists from Plan 1 T4. Default behaviour:
  ```ruby
  def advance_with_params(params)
    @collected = params.to_h.symbolize_keys
    resolve_entities!
    @state = :confirming
    { reply: confirmation_summary, agent_state: serialize }
  end
  ```
  Confirm-requiring agents (CreateCustomer, WalkInSession, etc.) inherit this default and benefit from it: when the Planner pre-feeds extracted params, the agent skips `:collecting` and goes straight to `:confirming` — surfacing a per-task confirmation that's redundant given the plan-level confirmation. To honour the spec's "one confirmation for the whole plan" guarantee, these agents bypass `:confirming` during Planner execution **only**: subclasses override `advance_with_params` to call their existing `resolve_and_confirm` then `handle_confirmation("yes")` shortcut. (Two ways to interpret this — see Task 4's decision note.)
- `Assistant::AI::Router::TASK_MAP` — 9 entries from Plan 3. Planner reads from it.
- `Assistant::AI::SessionStore` — `:active_plan` is one of `PAIRED_KEYS` (paired to nil), so `clear!(:active_plan)` removes only it.
- `Assistant::AI::Broadcaster.assistant(chat, content)` — emits user-visible message.
- `Assistant::AI::ToolExecutor.run(action, params)` — executes the action and returns `Result`.

---

## Task list

### Task 1: `Assistant::AI::PlannerDecomposer`

LLM service. Takes a multi-intent message + an array of v2 intent symbols. Returns an ordered array of `{ agent: <sym>, params: <hash> }` tuples.

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/planner_decomposer.rb`
- Create: `spec/ai_agents/assistant/ai/planner_decomposer_spec.rb`

- [ ] **Step 1: Write the failing spec.**

  Create `spec/ai_agents/assistant/ai/planner_decomposer_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::PlannerDecomposer do
    describe ".decompose (VCR — record manually)" do
      it "splits a queue-then-walk-in message into two tasks",
         vcr: { cassette_name: "assistant/ai/planner_decomposer/queue_and_walk_in" } do
        message = "queue Juan and start Maria's haircut session with John"
        intents = %i[queue_customer walk_in_session]

        tasks = described_class.decompose(message, intents)

        expect(tasks.size).to eq(2)

        queue = tasks.find { |t| t[:agent] == :queue_customer }
        walk  = tasks.find { |t| t[:agent] == :walk_in_session }

        expect(queue).to be_present
        expect(walk).to  be_present

        expect(queue[:params][:customer_name].to_s.downcase).to include("juan")
        expect(walk[:params][:customer_name].to_s.downcase).to include("maria")
        expect(walk[:params][:provider_name].to_s.downcase).to include("john")
      end
    end

    describe ".decompose — input validation" do
      it "drops unknown agent names from the LLM output" do
        chat_double = instance_double(RubyLLM::Chat)
        response    = instance_double(RubyLLM::Message,
          content: { tasks: [
            { agent: "walk_in_session", params: { customer_name: "Juan" } },
            { agent: "unknown_intent",  params: {} }
          ] }.to_json)

        allow(RubyLLM).to receive(:chat).and_return(chat_double)
        allow(chat_double).to receive(:with_schema).and_return(chat_double)
        allow(chat_double).to receive(:add_message)
        allow(chat_double).to receive(:ask).and_return(response)

        tasks = described_class.decompose("anything", %i[walk_in_session])
        expect(tasks.map { |t| t[:agent] }).to eq([:walk_in_session])
      end
    end
  end
  ```

- [ ] **Step 2: Run; confirm fail.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/planner_decomposer_spec.rb -e "input validation"
  ```
  Expected: `uninitialized constant Assistant::AI::PlannerDecomposer`.

- [ ] **Step 3: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/planner_decomposer.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      # LLM service: break a multi-intent message into an ordered task list
      # with pre-extracted params per task. The Planner consumes the output
      # and runs each task via the agent's advance_with_params entry point.
      class PlannerDecomposer
        class PlanSchema < RubyLLM::Schema
          array :tasks, description: "Ordered list of tasks to perform.", required: true do
            object do
              string :agent,
                description: "Intent name. Must be one of the supported v2 intents (e.g. queue_customer, walk_in_session, create_customer).",
                required: true
              object :params,
                description: "Pre-extracted fields for that intent (customer_name, service_names, provider_name, etc.). May be empty.",
                required: false
            end
          end
        end

        def self.decompose(user_message, intents)
          chat = RubyLLM.chat(
            model: "mistral-small-latest",
            provider: :mistral,
            assume_model_exists: true
          )
          chat.add_message(role: :system, content: system_prompt(intents))
          raw   = chat.with_schema(PlanSchema).ask(user_message).content
          data  = raw.is_a?(String) ? JSON.parse(raw) : raw
          tasks = Array(data["tasks"] || data[:tasks])

          tasks.filter_map { |t| normalize_task(t) }
        rescue JSON::ParserError
          []
        end

        def self.system_prompt(intents)
          <<~PROMPT
            You break a multi-intent staff message at a salon/barbershop/spa
            into an ordered list of discrete tasks. Each task names one of the
            known intents and includes whatever fields are mentioned in the
            message.

            Known intents (use only these — drop anything else):
            #{intents.join(", ")}

            For each task, include:
              - agent: the intent name from the list above
              - params: a hash of the fields explicitly mentioned for that task
                (customer_name, customer_code, service_names, provider_name,
                item_name, quantity, attribute, value, etc.)

            Return tasks in execution order — earlier tasks first.
          PROMPT
        end

        def self.normalize_task(raw_task)
          raw_task = raw_task.deep_symbolize_keys if raw_task.respond_to?(:deep_symbolize_keys)
          return nil unless raw_task[:agent]

          agent  = raw_task[:agent].to_sym
          return nil unless Router::TASK_MAP.key?(agent)

          {
            agent:  agent,
            params: (raw_task[:params] || {}).to_h.transform_keys(&:to_sym)
          }
        end
      end
    end
  end
  ```

  Notes:
  - Filters out unknown agents via `Router::TASK_MAP.key?` — keeps the LLM honest.
  - `JSON::ParserError` degrades to `[]` (Planner's caller treats empty as "could not decompose").
  - Schema uses nested `object` for `params` — RubyLLM::Schema supports `object` inside `array`. If that syntax is wrong for this gem version, fall back to a flat schema where each known param field is declared explicitly (less elegant but more robust).

- [ ] **Step 4: Run the input-validation spec; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/planner_decomposer_spec.rb -e "input validation"
  ```
  Expected: 1 example, 0 failures.

- [ ] **Step 5: Record the VCR cassette.**
  ```bash
  RERECORD_CASSETTES=1 with-rvm bin/rspec \
    spec/ai_agents/assistant/ai/planner_decomposer_spec.rb -e "VCR"
  ```
  Expected: 1 example, 0 failures. Cassette at `spec/cassettes/assistant/ai/planner_decomposer/queue_and_walk_in.yml`.

  If the schema's nested `object` syntax doesn't work (Mistral API returns malformed structure or RubyLLM raises), fall back to a flatter schema:
  ```ruby
  class PlanSchema < RubyLLM::Schema
    array :tasks, required: true do
      object do
        string :agent, required: true
        string :customer_name, required: false
        string :customer_code, required: false
        array  :service_names, required: false do
          string :service
        end
        string :provider_name, required: false
        string :attribute,     required: false
        string :value,         required: false
        string :item_name,     required: false
        string :item_kind,     required: false
        string :session_code,  required: false
      end
    end
  end
  ```
  Then in `normalize_task`, pluck the relevant keys into a `params` hash based on what was present.

- [ ] **Step 6: Verify autoload.**
  ```bash
  with-rvm bin/rails runner 'puts Assistant::AI::PlannerDecomposer'
  ```

- [ ] **Step 7: Stage (DO NOT COMMIT).**
  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/planner_decomposer.rb \
          spec/ai_agents/assistant/ai/planner_decomposer_spec.rb \
          spec/cassettes/assistant/ai/planner_decomposer/queue_and_walk_in.yml
  ```

---

### Task 2: `Assistant::AI::Planner` — core class

Plan envelope + confirmation gate + sequential execution + context threading. This is the largest task in Plan 4.

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/planner.rb`
- Create: `spec/ai_agents/assistant/ai/planner_spec.rb`

- [ ] **Step 1: Write the failing spec.**

  Create `spec/ai_agents/assistant/ai/planner_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Planner do
    let!(:account) { create(:account) }
    let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
    let(:chat)     { Assistant::ChatAI.find_or_create_by!(account: account, assistant_ai_model: ai_model) }

    let!(:provider) { create(:provider_profile, name: "John Santos") }
    let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
    let!(:juan)     { create(:customer_record, name: "Juan Dela Cruz") }
    let!(:maria)    { create(:customer_record, name: "Maria Santos") }

    describe "#plan" do
      let(:tasks) do
        [
          { agent: :queue_customer,  params: { customer_name: "Juan",  provider_name: "John" } },
          { agent: :walk_in_session, params: { customer_name: "Maria", service_names: ["haircut"], provider_name: "John" } }
        ]
      end

      before do
        allow(Assistant::AI::PlannerDecomposer).to receive(:decompose).and_return(tasks)
      end

      it "stores the plan in ai_session with awaiting_confirm = true" do
        described_class.new(chat).plan("queue Juan and start Maria's session with John",
                                        %i[queue_customer walk_in_session])

        plan = chat.reload.ai_session["active_plan"]
        expect(plan).to be_present
        expect(plan["awaiting_confirm"]).to eq(true)
        expect(plan["tasks"].size).to eq(2)
        expect(plan["current"]).to eq(0)
      end

      it "broadcasts a plan summary message" do
        expect(Assistant::AI::Broadcaster).to receive(:assistant)
          .with(chat, /Queue customer.+Walk in session|task.+task/i)
        described_class.new(chat).plan("anything", %i[queue_customer walk_in_session])
      end

      it "broadcasts a 'couldn't break this down' message and clears state when decomposition yields empty" do
        allow(Assistant::AI::PlannerDecomposer).to receive(:decompose).and_return([])

        expect(Assistant::AI::Broadcaster).to receive(:assistant)
          .with(chat, /couldn't break|one at a time/i)
        described_class.new(chat).plan("anything", %i[queue_customer walk_in_session])

        expect(chat.reload.ai_session).to eq({})
      end
    end

    describe "#resume — confirmation gate" do
      let(:plan_state) do
        {
          "tasks" => [{ "agent" => "queue_customer", "params" => { "customer_name" => "Juan", "provider_name" => "John" } }],
          "current" => 0,
          "results" => [],
          "awaiting_confirm" => true
        }
      end

      before do
        chat.update!(ai_session: { "active_plan" => plan_state })
      end

      it "cancels the plan on 'no' and clears active_plan" do
        expect(Assistant::AI::Broadcaster).to receive(:assistant).with(chat, /cancel/i)
        described_class.new(chat).resume("no")
        expect(chat.reload.ai_session).to eq({})
      end

      it "begins execution on 'yes' (one-task plan completes immediately)" do
        # The agent for queue_customer needs to find Juan + John and execute.
        expect {
          described_class.new(chat).resume("yes")
        }.to change(Calendar::Event, :count).by(1)

        expect(chat.reload.ai_session).to eq({})
      end
    end

    describe "#resume — sequential execution with context threading" do
      let(:plan_state) do
        {
          "tasks" => [
            { "agent" => "create_customer",  "params" => { "full_name" => "Pedro Santos" } },
            { "agent" => "walk_in_session",  "params" => { "service_names" => ["haircut"], "provider_name" => "John" } }
          ],
          "current" => 0,
          "results" => [],
          "awaiting_confirm" => false
        }
      end

      before do
        chat.update!(ai_session: { "active_plan" => plan_state })
      end

      it "creates Pedro, threads his code into task 2, and starts his session" do
        expect {
          described_class.new(chat).resume("yes")
        }.to change(Customer::Record, :count).by(1)
         .and change(Commerce::Order, :count).by(1)

        new_customer = Customer::Record.find_by(name: "Pedro Santos")
        expect(new_customer).to be_present
        expect(Calendar::Event.where(customer: new_customer)).to exist
      end
    end

    describe "#resume — mid-task NeedsClarification" do
      let!(:juan_reyes) { create(:customer_record, name: "Juan Reyes") } # creates ambiguity
      let(:plan_state) do
        {
          "tasks" => [
            { "agent" => "queue_customer", "params" => { "customer_name" => "Juan", "provider_name" => "John" } }
          ],
          "current" => 0,
          "results" => [],
          "awaiting_confirm" => false
        }
      end

      before do
        chat.update!(ai_session: { "active_plan" => plan_state })
      end

      it "pauses the plan and broadcasts the clarification reply" do
        expect(Assistant::AI::Broadcaster).to receive(:assistant).with(chat, /which one|multiple/i)
        described_class.new(chat).resume("yes")

        active_plan = chat.reload.ai_session["active_plan"]
        expect(active_plan["active_agent"]).to eq("queue_customer")
        expect(active_plan["agent_state"]).to be_present
      end
    end
  end
  ```

- [ ] **Step 2: Run; confirm fail.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/planner_spec.rb
  ```
  Expected: `uninitialized constant Assistant::AI::Planner`.

- [ ] **Step 3: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/planner.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      class Planner
        def initialize(chat)
          @chat    = chat
          @session = SessionStore.load(chat)
        end

        def plan(user_message, intents)
          tasks = PlannerDecomposer.decompose(user_message, intents)

          if tasks.empty?
            Broadcaster.assistant(@chat, "I couldn't break this down — try one at a time.")
            return
          end

          plan_state = {
            tasks:            tasks,
            current:          0,
            results:          [],
            awaiting_confirm: true
          }

          SessionStore.save(@chat, active_plan: plan_state)
          Broadcaster.assistant(@chat, plan_summary(tasks))
        end

        def resume(user_message)
          plan_state = (@session[:active_plan] || {}).deep_symbolize_keys

          if plan_state[:awaiting_confirm]
            handle_confirmation(plan_state, user_message)
          elsif plan_state[:active_agent]
            delegate_to_active_task(plan_state, user_message)
          else
            # Edge case: plan exists but neither awaiting_confirm nor active_agent.
            # Resume execution from current.
            execute_next_task(plan_state)
          end
        end

        private

        def handle_confirmation(plan_state, user_message)
          unless Assistant::BaseAgent.affirmative?(user_message)
            cancel_plan
            return
          end

          plan_state[:awaiting_confirm] = false
          SessionStore.save(@chat, active_plan: plan_state)
          execute_next_task(plan_state)
        end

        def cancel_plan
          SessionStore.clear!(@chat, :active_plan)
          Broadcaster.assistant(@chat, "Plan cancelled. What would you like to do?")
        end

        def execute_next_task(plan_state)
          if plan_state[:current] >= plan_state[:tasks].size
            SessionStore.clear!(@chat, :active_plan)
            Broadcaster.assistant(@chat, plan_complete_summary(plan_state[:results]))
            return
          end

          task        = plan_state[:tasks][plan_state[:current]]
          agent_sym   = task[:agent].to_sym
          agent_class = Router::TASK_MAP.fetch(agent_sym)
          result      = agent_class.new.advance_with_params(task[:params] || {})
          handle_task_result(plan_state, task, agent_sym, result)
        rescue Assistant::NeedsClarification => e
          pause_for_input(plan_state, task[:agent].to_sym, e.agent_state, e.reply)
        end

        def delegate_to_active_task(plan_state, user_message)
          agent_sym   = plan_state[:active_agent].to_sym
          agent_class = Router::TASK_MAP.fetch(agent_sym)
          result      = agent_class.new(plan_state[:agent_state] || {}).advance(user_message)
          task        = plan_state[:tasks][plan_state[:current]]
          handle_task_result(plan_state, task, agent_sym, result)
        rescue Assistant::NeedsClarification => e
          pause_for_input(plan_state, agent_sym, e.agent_state, e.reply)
        end

        def handle_task_result(plan_state, task, agent_sym, result)
          if result[:done] && result[:action]
            outcome = ToolExecutor.run(result[:action], result[:params])
            plan_state[:results] << { task: agent_sym, summary: result[:summary], ok: outcome.ok? }
            plan_state[:current] += 1
            plan_state.delete(:active_agent)
            plan_state.delete(:agent_state)
            thread_context_forward(plan_state, outcome)
            SessionStore.save(@chat, active_plan: plan_state)
            execute_next_task(plan_state)
          elsif result[:done]
            plan_state[:results] << { task: agent_sym, summary: result[:summary] || result[:reply], ok: true }
            plan_state[:current] += 1
            plan_state.delete(:active_agent)
            plan_state.delete(:agent_state)
            SessionStore.save(@chat, active_plan: plan_state)
            execute_next_task(plan_state)
          else
            pause_for_input(plan_state, agent_sym, result[:agent_state], result[:reply])
          end
        end

        def pause_for_input(plan_state, agent_sym, agent_state, reply)
          plan_state[:active_agent] = agent_sym
          plan_state[:agent_state]  = agent_state
          SessionStore.save(@chat, active_plan: plan_state)
          Broadcaster.assistant(@chat, reply)
        end

        # When a task creates or resolves a customer, propagate the customer_code
        # into subsequent tasks that haven't specified one.
        def thread_context_forward(plan_state, outcome)
          return unless outcome.respond_to?(:ok?) && outcome.ok?

          customer = customer_from(outcome.payload)
          return unless customer.respond_to?(:code)

          plan_state[:tasks][plan_state[:current]..].each do |t|
            t[:params][:customer_code] ||= customer.code
          end
        end

        def customer_from(payload)
          return payload if payload.is_a?(Customer::Record)
          return nil unless payload.is_a?(Hash)

          payload[:customer] ||
            (payload[:order].respond_to?(:customer) && payload[:order].customer) ||
            nil
        end

        def plan_summary(tasks)
          lines = ["I'll run the following tasks in order:"]
          tasks.each_with_index do |task, i|
            lines << "  #{i + 1}. #{task[:agent].to_s.humanize} — #{summarise_params(task[:params] || {})}"
          end
          lines << ""
          lines << "Reply yes to confirm all, or no to cancel."
          lines.join("\n")
        end

        def plan_complete_summary(results)
          lines = ["All tasks completed:"]
          results.each_with_index { |r, i| lines << "  #{i + 1}. #{r[:summary]}" }
          lines.join("\n")
        end

        def summarise_params(params)
          params.map { |k, v| "#{k}: #{format_param_value(v)}" }.join(", ")
        end

        def format_param_value(value)
          value.is_a?(Array) ? value.join(", ") : value.to_s
        end
      end
    end
  end
  ```

- [ ] **Step 4: Run; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/planner_spec.rb
  ```
  Expected: 6 examples, 0 failures.

  **If the "begins execution on yes" example fails** because `QueueCustomerAgent` requires confirmation (`advance_with_params` returns `{ reply:, agent_state:, state: :confirming }` rather than executing) — that's the bug the spec catches. The Planner-level confirmation is supposed to replace per-agent confirmations during plan execution. Task 4 fixes this by adding `advance_with_params` overrides for no-confirm agents AND a Planner-only fast-path for confirm-requiring agents (see Task 4 implementation note).

  **For the moment, the failing test means Task 4 is needed before this spec passes fully.** Mark the 1-2 failing examples as `pending` if needed and proceed to Task 4. Re-enable + verify after T4.

- [ ] **Step 5: Verify autoload.**
  ```bash
  with-rvm bin/rails runner 'puts Assistant::AI::Planner'
  ```

- [ ] **Step 6: Stage (DO NOT COMMIT).**
  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/planner.rb \
          spec/ai_agents/assistant/ai/planner_spec.rb
  ```

---

### Task 3: `advance_with_params` overrides for read-only / no-confirm agents

`FindCustomerAgent` is read-only and has no `:confirming` state at all in `#advance`. Its `advance_with_params` should execute the lookup immediately and return `{ reply:, done: true, summary: }` (the no-action terminal shape).

`FinishSessionAgent` is single-state — `#advance` already goes `:resolving → :done` directly. Its `advance_with_params` should mirror `#advance` but use pre-extracted params instead of calling FieldExtractor.

For confirm-requiring agents (CreateCustomer, UpdateCustomer, QueueCustomer, WalkInSession, AddOrder, RemoveOrder, IssueInvoice): the spec says "one confirmation for the whole plan". When the Planner calls `advance_with_params(task[:params])` and a confirm-requiring agent returns `{ reply:, agent_state: }` (confirmation prompt), the Planner currently treats that as "pause for input" and broadcasts the per-agent prompt — defeating the single-confirmation guarantee.

**Decision:** add a Planner-only fast-path. After `advance_with_params` returns, if the result is `{ reply:, agent_state: }` with `state == :confirming`, the Planner immediately calls `agent.advance("yes")` to execute (since the plan-level "yes" already confirmed the whole batch). This honours the spec without requiring per-agent overrides for confirm-requiring agents.

**This is part of Task 3 because it affects how `advance_with_params` interacts with the Planner.** It's a modification to `Planner.execute_next_task` after Task 2 lands.

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/ai/agents/find_customer_agent.rb`
- Modify: `app/domains/assistant/ai_agents/assistant/ai/agents/finish_session_agent.rb`
- Modify: `app/domains/assistant/ai_agents/assistant/ai/planner.rb` (auto-confirm fast-path)
- Modify: `spec/ai_agents/assistant/ai/agents/find_customer_agent_spec.rb` (append)
- Modify: `spec/ai_agents/assistant/ai/agents/finish_session_agent_spec.rb` (append)

- [ ] **Step 1: Append spec for FindCustomerAgent#advance_with_params.**

  In `spec/ai_agents/assistant/ai/agents/find_customer_agent_spec.rb`, before final `end`:
  ```ruby
    describe "#advance_with_params" do
      it "executes the lookup immediately without confirmation" do
        result = described_class.new.advance_with_params(customer_name: "Juan")
        expect(result[:done]).to be true
        expect(result[:reply]).to include("Juan Dela Cruz", juan.code)
      end

      it "raises NeedsClarification with no search criteria" do
        expect {
          described_class.new.advance_with_params({})
        }.to raise_error(Assistant::NeedsClarification)
      end
    end
  ```

- [ ] **Step 2: Run; confirm fail.**

- [ ] **Step 3: Add the override to FindCustomerAgent.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/agents/find_customer_agent.rb`. Add inside the class body (after `#advance`):
  ```ruby
        def advance_with_params(params)
          @collected = params.to_h.symbolize_keys
          query      = build_query
          raise_missing_query! if query.blank?

          results = Customer::Record.search(query).to_a
          @state  = :done
          { reply: format_results(results), done: true, summary: "Lookup complete." }
        end
  ```

- [ ] **Step 4: Run; confirm green.**

- [ ] **Step 5: Append spec for FinishSessionAgent#advance_with_params.**

  In `spec/ai_agents/assistant/ai/agents/finish_session_agent_spec.rb`, before final `end`:
  ```ruby
    describe "#advance_with_params" do
      it "executes the finish immediately when given a customer code" do
        event  # build via let!
        result = described_class.new.advance_with_params(customer_code: customer.code)
        expect(result[:done]).to be true
        expect(result[:action]).to eq(:finish_session)
        expect(result[:params][:event]).to eq(event)
      end

      it "raises NeedsClarification when no identifier is given" do
        expect {
          described_class.new.advance_with_params({})
        }.to raise_error(Assistant::NeedsClarification)
      end
    end
  ```

- [ ] **Step 6: Run; confirm fail.**

- [ ] **Step 7: Add the override to FinishSessionAgent.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/agents/finish_session_agent.rb`. Add inside the class body (after `#advance`):
  ```ruby
        def advance_with_params(params)
          @collected = params.to_h.symbolize_keys
          event      = resolve_event

          @state = :done
          {
            action:  :finish_session,
            params:  { event: event },
            done:    true,
            summary: "Session finished for #{event.customer.full_name}."
          }
        end
  ```

- [ ] **Step 8: Run; confirm green.**

- [ ] **Step 9: Add the Planner auto-confirm fast-path.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/planner.rb`. In the `execute_next_task` method body, replace:
  ```ruby
        task        = plan_state[:tasks][plan_state[:current]]
        agent_sym   = task[:agent].to_sym
        agent_class = Router::TASK_MAP.fetch(agent_sym)
        result      = agent_class.new.advance_with_params(task[:params] || {})
        handle_task_result(plan_state, task, agent_sym, result)
  ```
  With:
  ```ruby
        task        = plan_state[:tasks][plan_state[:current]]
        agent_sym   = task[:agent].to_sym
        agent_class = Router::TASK_MAP.fetch(agent_sym)
        agent       = agent_class.new
        result      = agent.advance_with_params(task[:params] || {})

        # Plan-level "yes" already confirmed the batch. If a confirm-requiring
        # agent paused at :confirming, auto-advance it past confirmation.
        if pending_confirmation?(result)
          result = agent.advance("yes")
        end

        handle_task_result(plan_state, task, agent_sym, result)
  ```

  Then add the helper:
  ```ruby
        def pending_confirmation?(result)
          return false unless result.is_a?(Hash)
          return false if result[:done]
          return false unless result[:agent_state]
          result[:agent_state][:state].to_s == "confirming"
        end
  ```

- [ ] **Step 10: Re-run the Planner spec to confirm the auto-confirm fast-path makes the "begins execution on yes" example pass.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/planner_spec.rb
  ```
  Expected: 6 examples, 0 failures.

- [ ] **Step 11: Re-run both no-confirm agent specs to verify no regressions.**
  ```bash
  with-rvm bin/rspec \
    spec/ai_agents/assistant/ai/agents/find_customer_agent_spec.rb \
    spec/ai_agents/assistant/ai/agents/finish_session_agent_spec.rb
  ```

- [ ] **Step 12: Stage (DO NOT COMMIT).**
  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/agents/find_customer_agent.rb \
          app/domains/assistant/ai_agents/assistant/ai/agents/finish_session_agent.rb \
          app/domains/assistant/ai_agents/assistant/ai/planner.rb \
          spec/ai_agents/assistant/ai/agents/find_customer_agent_spec.rb \
          spec/ai_agents/assistant/ai/agents/finish_session_agent_spec.rb
  ```

---

### Task 4: Wire Planner into Router

`Router#route` must check `active_plan` BEFORE `active_agent` (since a paused plan may also have an `active_agent` key inside). `dispatch` must route `:multi` to `Planner.plan` instead of the current "not yet supported" stub.

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/ai/router.rb`
- Modify: `spec/ai_agents/assistant/ai/router_spec.rb`

- [ ] **Step 1: Append router specs for the two new branches.**

  In `spec/ai_agents/assistant/ai/router_spec.rb`, before the final `end`:
  ```ruby
    describe "#route — multi intent (Planner wired)" do
      let!(:juan) { create(:customer_record, name: "Juan Dela Cruz") }
      let!(:provider) { create(:provider_profile, name: "John Santos") }

      before do
        allow(Assistant::AI::IntentClassifier).to receive(:classify)
          .and_return(intent: :multi, intents: [:queue_customer, :find_customer])
        allow(Assistant::AI::PlannerDecomposer).to receive(:decompose)
          .and_return([
            { agent: :queue_customer, params: { customer_name: "Juan", provider_name: "John" } },
            { agent: :find_customer,  params: { customer_name: "Juan" } }
          ])
      end

      it "stores active_plan and broadcasts the plan summary" do
        described_class.new(chat).route("queue Juan and find Juan again")
        plan = chat.reload.ai_session["active_plan"]
        expect(plan).to be_present
        expect(plan["awaiting_confirm"]).to eq(true)
      end
    end

    describe "#route — resumes active_plan before active_agent" do
      before do
        chat.update!(ai_session: {
          "active_plan" => {
            "tasks"            => [{ "agent" => "find_customer", "params" => { "customer_name" => "Juan" } }],
            "current"          => 0,
            "results"          => [],
            "awaiting_confirm" => true
          }
        })
      end

      it "calls Planner.resume, not single-agent dispatch" do
        planner_double = instance_double(Assistant::AI::Planner, resume: nil)
        expect(Assistant::AI::Planner).to receive(:new).with(chat).and_return(planner_double)
        expect(planner_double).to receive(:resume).with("yes")

        described_class.new(chat).route("yes")
      end
    end
  ```

- [ ] **Step 2: Run; confirm fail.** First spec fails because `:multi` still hits the stub; second fails because Router doesn't yet check `active_plan`.
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/router_spec.rb -e "multi intent (Planner wired)|active_plan before"
  ```

- [ ] **Step 3: Update the Router.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/router.rb`. Find the existing `def route(user_message)` method and replace:
  ```ruby
        def route(user_message)
          assert_tenant!

          # Phase 6 (Plan 4): return Planner.new(@chat).resume(user_message) if @session[:active_plan]
          return resume_active_agent(user_message) if @session[:active_agent]

          classification = classify(user_message)
          dispatch(classification, user_message)
        end
  ```
  With:
  ```ruby
        def route(user_message)
          assert_tenant!

          return Planner.new(@chat).resume(user_message) if @session[:active_plan]
          return resume_active_agent(user_message)       if @session[:active_agent]

          classification = classify(user_message)
          dispatch(classification, user_message)
        end
  ```

  Then find the existing `:multi` branch in `dispatch`:
  ```ruby
          when :multi
            # Phase 6 (Plan 4): Planner.new(@chat).plan(user_message, classification[:intents])
            Broadcaster.assistant(@chat, "Multi-step requests aren't supported yet — try one at a time.")
  ```
  Replace with:
  ```ruby
          when :multi
            Planner.new(@chat).plan(user_message, classification[:intents])
  ```

- [ ] **Step 4: Run the Router specs; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/router_spec.rb
  ```
  Expected: 10 examples, 0 failures (8 pre-existing + 2 new).

- [ ] **Step 5: Stage (DO NOT COMMIT).**
  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/router.rb \
          spec/ai_agents/assistant/ai/router_spec.rb
  ```

---

### Task 5: End-to-end multi-intent feature spec

Drives a real multi-intent message through `ChatAskJob` → `Router` → `Planner` → agents → ToolExecutor → DB. VCR-backed; cassette recorded inline.

**Files:**
- Create: `spec/ai_agents/assistant/ai/feature/multi_intent_spec.rb`

- [ ] **Step 1: Write the spec.**

  Create `spec/ai_agents/assistant/ai/feature/multi_intent_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe "v2 — multi-intent end-to-end", type: :feature do
    let!(:account) { create(:account) }
    let(:organization) { Organization.current }
    let!(:provider) { create(:provider_profile, name: "John Santos") }
    let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
    let!(:juan)     { create(:customer_record, name: "Juan Dela Cruz") }
    let!(:maria)    { create(:customer_record, name: "Maria Santos") }

    before do
      organization.update!(care_connect_v2_enabled: true)
      Current.account      = account
      Current.organization = organization
    end

    after do
      Current.account      = nil
      Current.organization = nil
    end

    def perform_message(message)
      Assistant::ChatAskJob.new.perform(account.id, "message" => message)
    end

    def chat
      Assistant::ChatAI.find_or_create_by!(account: account)
    end

    # v1's transient_system_messages emit assistant-role JSON envelopes. Filter to plain text.
    def last_assistant_message
      chat.assistant_messages
          .where(role: "assistant")
          .where.not("content LIKE ?", '{"transient_system_messages%')
          .reorder(created_at: :desc)
          .first
    end

    it "queues Juan and starts Maria's session on a single confirmation",
       vcr: { cassette_name: "assistant/ai/feature/multi_intent" } do
      expect(Organization.current.care_connect_v2?).to eq(true)

      # Turn 1: multi-intent free-text request
      perform_message("queue Juan with John and start a haircut session with Maria Santos for John")
      reply = last_assistant_message.content
      expect(reply).to match(/queue.+customer|walk.in.session|tasks/i)
      expect(reply).to match(/reply yes/i)

      # Turn 2: confirm all
      perform_message("yes")
      reply = last_assistant_message.content
      expect(reply).to match(/completed/i)

      # Side effects: queue entry + walk-in event + order
      expect(Calendar::Event.where(customer: juan, status: :upcoming)).to exist
      expect(Calendar::Event.where(customer: maria, status: :in_session)).to exist
      expect(Commerce::Order.where(customer: maria)).to exist
    end
  end
  ```

- [ ] **Step 2: Verify it parses (no execution).**
  ```bash
  with-rvm bin/rspec --dry-run spec/ai_agents/assistant/ai/feature/multi_intent_spec.rb
  ```

- [ ] **Step 3: Record the cassette.**
  ```bash
  RERECORD_CASSETTES=1 with-rvm bin/rspec spec/ai_agents/assistant/ai/feature/multi_intent_spec.rb
  ```

  If the LLM classifies the message differently than expected (e.g. returns `:walk_in_session` only instead of `:multi`), look at the cassette response and either:
  - Tweak the phrasing in the test message to be more clearly multi-intent (e.g. add explicit "and then" connector)
  - Adjust the IntentClassifier prompt — but be cautious of regressions in existing single-intent classifications

  Re-run after any adjustment. Cassette path: `spec/cassettes/assistant/ai/feature/multi_intent.yml`.

- [ ] **Step 4: Verify it passes on cassette replay.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/feature/multi_intent_spec.rb
  ```
  Expected: 1 example, 0 failures.

- [ ] **Step 5: Run the FULL v2 spec suite as a final sanity check.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai spec/models/calendar/event_enqueue_spec.rb
  ```
  Expected: 0 failures. Cumulative example count from Plans 1+2+3+4 (>120 examples).

- [ ] **Step 6: Stage (DO NOT COMMIT).**
  ```bash
  git add spec/ai_agents/assistant/ai/feature/multi_intent_spec.rb \
          spec/cassettes/assistant/ai/feature/multi_intent.yml
  ```

---

## Closing checklist

After all tasks above are complete, verify:

- [ ] `Router::TASK_MAP` has **9 entries** — unchanged from Plan 3.
- [ ] `Router#route` checks `active_plan` BEFORE `active_agent`.
- [ ] `Router#dispatch` `:multi` calls `Planner.new(@chat).plan(...)`.
- [ ] `FindCustomerAgent` and `FinishSessionAgent` have `advance_with_params` overrides.
- [ ] `Planner.execute_next_task` has the auto-confirm fast-path for confirm-requiring agents.
- [ ] `with-rvm bin/rspec spec/ai_agents/assistant/ai` runs green (all VCR cassettes recorded).
- [ ] No v1 regressions: `with-rvm bin/rspec spec/ai_agents/customer spec/ai_agents/calendar spec/ai_agents/commerce spec/ai_agents/provider spec/ai_agents/assistant` baseline unchanged.
- [ ] Three new VCR cassettes in place: `planner_decomposer/queue_and_walk_in.yml`, `feature/multi_intent.yml`, plus any existing cassettes for agents that get exercised through the multi-intent feature spec.
- [ ] No production org has `care_connect_v2_enabled: true`. Plan 4 closes Phase 6; rollout is Phase 8 (separate workstream).

## Out of scope for Plan 4

- Multi-intent with > 2 tasks — works architecturally (Planner is task-agnostic) but is not explicitly tested. Add coverage if real usage emerges.
- Plan retry / step-level recovery (deferred — partial-failure UX is "user starts fresh" per spec).
- Cross-task parallelism (deferred — sequential only).
- Embedding centroid retraining (Phase 7 — operational).
- Production rollout, FB Messenger migration, v1 sunset (Phases 8-9).
