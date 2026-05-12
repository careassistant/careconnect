# Care Connect v2 — QueueCustomer & FinishSession Agents (Plan 3 of 4)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the remaining two single-intent agents — `QueueCustomerAgent` (add a customer to the waiting list without starting the session) and `FinishSessionAgent` (end an in-progress session and trigger checkout) — bringing v2 single-intent coverage to 9 of 9 intents.

**Architecture:** Two new vertical slices following the Plan 2 template. New `Calendar::Event.enqueue!` class method (queue without starting). New `Assistant::AI::SessionOrchestrator.finish!` class method (mutate event to `:occured`, trigger order checkout via existing `Calendar::CheckoutOrderJob`). Per spec §3, `FinishSessionAgent` has NO `:confirming` state — it's `:resolving → :done` directly, mirroring `FindCustomerAgent`.

**Tech Stack:** Ruby 3.x · Rails 8 · `ruby_llm` (Mistral Small) · `RubyLLM::Schema` · existing v1 models (`Calendar::Event`, `Commerce::Order`, `Calendar::CheckoutOrderJob`) · RSpec + FactoryBot + VCR.

**Source spec:** `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md` (Phase 5)

**Plan boundary:** Plan 3 covers the last two single-intent agents. Plan 4 covers Phase 6 (Planner + multi-intent + `advance_with_params` overrides). Phases 7-9 (centroid retraining, production rollout, v1 sunset) are operational, not plans.

**Conventions** (carried from Plans 1-2):
- `with-rvm bin/rspec <path>`. RVM must be sourced.
- VCR cassettes recorded inline by the subagent (user has granted authority).
- No `git commit`. User reviews + commits.
- Agents emit MODEL OBJECTS in action params. `NeedsClarification` for ambiguity.
- Each agent is a vertical slice: new schema/extractor → new action → agent class → router wire.

---

## File Map

### New files

| Path | Responsibility |
|---|---|
| `app/domains/assistant/ai_agents/assistant/ai/agents/queue_customer_agent.rb` | `:queue_customer` workflow |
| `app/domains/assistant/ai_agents/assistant/ai/agents/finish_session_agent.rb` | `:finish_session` workflow (no `:confirming`) |

### Modified files

| Path | Change |
|---|---|
| `app/domains/calendar/models/calendar/event.rb` | Add `Calendar::Event.enqueue!(customer:, provider:)` (queue without start) |
| `app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb` | Add `SessionOrchestrator.finish!(event:)` |
| `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb` | Add 2 schemas + 2 extractor methods |
| `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb` | Add 2 action methods |
| `app/domains/assistant/ai_agents/assistant/ai/router.rb` | Expand TASK_MAP to 9 entries |

### New test files

| Path | Covers |
|---|---|
| `spec/models/calendar/event_enqueue_spec.rb` | `Calendar::Event.enqueue!` |
| `spec/ai_agents/assistant/ai/session_orchestrator_finish_spec.rb` | `SessionOrchestrator.finish!` |
| `spec/ai_agents/assistant/ai/agents/queue_customer_agent_spec.rb` | Unit |
| `spec/ai_agents/assistant/ai/agents/finish_session_agent_spec.rb` | Unit |

---

## Resolved API contracts (audited)

- v1's `Calendar::ChatAgent::Tools::Queue` chains `to_owner.events.queue.for(customer).queue_with_details(title:)` then `save!(context: :queue)`. New v2 helper `Calendar::Event.enqueue!` wraps this exact idiom.
- v1's `Calendar::ChatAgent::Tools::FinishSession` mutates the event: `duration = nil`, `ends_at = Time.zone.now`, `status = :occured`, then `save!(context: :queue)`, then triggers `Calendar::CheckoutOrderJob.perform_later(event_booking_id: event.id)`.
- `Calendar::CheckoutOrderJob#perform(event_booking_id:)` finds the order via `Commerce::Order.find_by!(created_by: booking)` and transitions it to `:checking_out`. Returns nothing significant.
- `Calendar::Event.enqueue_and_start!(customer:, provider:, title:)` — committed in Plan 1 T13. The new `Calendar::Event.enqueue!` is its sibling minus the `status_in_session!` final call.

---

## Task list

### Task 1: `Calendar::Event.enqueue!` + `SessionOrchestrator.finish!`

Both are prerequisites for the two agents. Land them together so the agents have working dependencies.

**Files:**
- Modify: `app/domains/calendar/models/calendar/event.rb`
- Modify: `app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb`
- Create: `spec/models/calendar/event_enqueue_spec.rb`
- Create: `spec/ai_agents/assistant/ai/session_orchestrator_finish_spec.rb`

- [ ] **Step 1: Write the failing spec for `Calendar::Event.enqueue!`.**

  Create `spec/models/calendar/event_enqueue_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Calendar::Event, ".enqueue!" do
    let(:customer) { create(:customer_record) }
    let(:provider) { create(:provider_profile) }

    it "creates an event in :upcoming state (queued, not yet started)" do
      event = described_class.enqueue!(customer: customer, provider: provider)
      expect(event).to be_persisted
      expect(event).to be_status_upcoming
      expect(event.starts_at).to be_present
    end

    it "links customer + polymorphic owner correctly" do
      event = described_class.enqueue!(customer: customer, provider: provider)
      expect(event.customer).to eq(customer)
      expect(event.owner).to eq(provider)
    end

    it "is transactional — failure to save rolls back the event" do
      allow_any_instance_of(described_class).to receive(:save!).and_raise(ActiveRecord::RecordInvalid)
      expect {
        begin
          described_class.enqueue!(customer: customer, provider: provider)
        rescue ActiveRecord::RecordInvalid
        end
      }.not_to change(described_class, :count)
    end
  end
  ```

- [ ] **Step 2: Run; confirm fail.**
  ```bash
  with-rvm bin/rspec spec/models/calendar/event_enqueue_spec.rb
  ```
  Expected: `NoMethodError: undefined method 'enqueue!'`.

- [ ] **Step 3: Implement `Calendar::Event.enqueue!`.**

  In `app/domains/calendar/models/calendar/event.rb`, after the existing `enqueue_and_start!` class method (search for `def self.enqueue_and_start!`), add:
  ```ruby
      def self.enqueue!(customer:, provider:, title: nil, starts_at: Time.zone.now)
        transaction do
          resolved_title = title.presence || Customer.t(:appointment, name: customer.full_name)
          event = new(customer: customer, owner: provider, starts_at: starts_at)
          event.queue_with_details(title: resolved_title)
          event.save!(context: :queue)
          event
        end
      end
  ```

- [ ] **Step 4: Run; confirm green.**
  ```bash
  with-rvm bin/rspec spec/models/calendar/event_enqueue_spec.rb
  ```
  Expected: 3 examples, 0 failures.

- [ ] **Step 5: Write the failing spec for `SessionOrchestrator.finish!`.**

  Create `spec/ai_agents/assistant/ai/session_orchestrator_finish_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::SessionOrchestrator, ".finish!" do
    let(:customer) { create(:customer_record) }
    let(:provider) { create(:provider_profile) }
    let(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }

    let!(:result) do
      described_class.start!(customer: customer, provider: provider, services: [service])
    end

    let(:event) { result[:event] }
    let(:order) { result[:order] }

    it "transitions the event to :occured with ends_at set" do
      finish_result = described_class.finish!(event: event)
      expect(finish_result[:event]).to be_status_occured
      expect(finish_result[:event].ends_at).to be_present
    end

    it "transitions the order to :checking_out via CheckoutOrderJob" do
      described_class.finish!(event: event)
      expect(order.reload.status.to_s).to eq("checking_out")
    end

    it "returns a payload with both the finished event and the order" do
      finish_result = described_class.finish!(event: event)
      expect(finish_result[:event]).to eq(event.reload)
      expect(finish_result[:order]).to eq(order.reload)
    end
  end
  ```

- [ ] **Step 6: Run; confirm fail.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/session_orchestrator_finish_spec.rb
  ```

- [ ] **Step 7: Implement `SessionOrchestrator.finish!`.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb`. After the existing `def self.start!` method (inside the `class SessionOrchestrator` body), add:
  ```ruby
        def self.finish!(event:)
          ActiveRecord::Base.transaction do
            event.duration = nil
            event.ends_at  = Time.zone.now
            event.status   = :occured
            event.save!(context: :queue)

            Calendar::CheckoutOrderJob.new.perform(event_booking_id: event.id)
            order = Commerce::Order.find_by!(created_by: event)

            { event: event.reload, order: order.reload, customer: event.customer }
          end
        end
  ```

  Notes:
  - Mirrors v1's `Calendar::ChatAgent::Tools::FinishSession.finish_event` + `complete_order_from`.
  - `Calendar::CheckoutOrderJob.new.perform(...)` runs synchronously (no ActiveJob enqueue) — same pattern as Plan 2's `:issue_invoice` action.
  - The customer is included in the payload for Planner context-forward in Plan 4.

- [ ] **Step 8: Run; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/session_orchestrator_finish_spec.rb
  ```
  Expected: 3 examples, 0 failures.

- [ ] **Step 9: Verify autoload (no autoload changes — just method additions).**
  ```bash
  with-rvm bin/rails runner 'puts Calendar::Event.respond_to?(:enqueue!); puts Assistant::AI::SessionOrchestrator.respond_to?(:finish!)'
  ```
  Expected: `true` printed twice.

- [ ] **Step 10: Stage (DO NOT COMMIT).**
  ```bash
  git add app/domains/calendar/models/calendar/event.rb \
          app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb \
          spec/models/calendar/event_enqueue_spec.rb \
          spec/ai_agents/assistant/ai/session_orchestrator_finish_spec.rb
  ```

---

### Task 2: `QueueCustomerAgent` — vertical slice

Workflow: `:resolving → :confirming → :done`. Extract `customer_code OR customer_name` (required) and optional `provider_name`. Resolve customer + optionally resolve provider (if no provider specified, agent asks for one — NO auto-assign for v2). Confirm. On yes → `:enqueue_customer` action → `Calendar::Event.enqueue!`.

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb` (add QueueCustomerSchema + method)
- Modify: `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb` (add `#enqueue_customer`)
- Modify: `app/domains/assistant/ai_agents/assistant/ai/router.rb` (add `queue_customer:` to TASK_MAP)
- Create: `app/domains/assistant/ai_agents/assistant/ai/agents/queue_customer_agent.rb`
- Create: `spec/ai_agents/assistant/ai/agents/queue_customer_agent_spec.rb`
- Modify: `spec/ai_agents/assistant/ai/field_extractor_spec.rb` (append VCR spec)
- Modify: `spec/ai_agents/assistant/ai/tool_executor_spec.rb` (append unit spec)
- Modify: `spec/ai_agents/assistant/ai/router_spec.rb` (extend TASK_MAP assertion)

- [ ] **Step 1: Add FieldExtractor schema + method.**

  In `field_extractor.rb`, after the last existing schema (`IssueInvoiceSchema`):
  ```ruby
        class QueueCustomerSchema < RubyLLM::Schema
          string :customer_code,
            description: "Customer code (e.g. C-ABC) if mentioned.",
            required: false
          string :customer_name,
            description: "Customer name if the code is not given.",
            required: false
          string :provider_name,
            description: "Provider/staff name the customer should be queued to.",
            required: false
        end
  ```

  Then after `extract_invoice_fields`:
  ```ruby
        def self.extract_queue_fields(user_message)
          chat = RubyLLM.chat(
            model: "mistral-small-latest",
            provider: :mistral,
            assume_model_exists: true
          )
          chat.add_message(role: :system, content: <<~PROMPT)
            You extract fields from a request to queue a customer at a
            salon/barbershop/spa — adding them to the waiting list to be served
            by a provider later. This is NOT starting a session immediately
            (that's walk_in_session) — only queuing.

            Extract:
              - customer_code OR customer_name (one is required)
              - provider_name: the staff member to queue them with (if mentioned)
          PROMPT
          raw  = chat.with_schema(QueueCustomerSchema).ask(user_message).content
          data = raw.is_a?(String) ? JSON.parse(raw) : raw
          data.transform_keys(&:to_sym)
        rescue JSON::ParserError
          {}
        end
  ```

- [ ] **Step 2: Append FieldExtractor VCR spec.** In `spec/ai_agents/assistant/ai/field_extractor_spec.rb`, before final `end`:
  ```ruby
    describe ".extract_queue_fields (VCR — record manually)" do
      it "extracts customer name and provider name",
         vcr: { cassette_name: "assistant/ai/field_extractor/queue_customer" } do
        result = described_class.extract_queue_fields(
          "queue Juan Dela Cruz with John"
        )
        expect(result[:customer_name]).to match(/juan/i)
        expect(result[:provider_name]).to match(/john/i)
      end
    end
  ```

- [ ] **Step 3: Append ToolExecutor unit spec.** Before final `end`:
  ```ruby
    describe "#enqueue_customer" do
      let(:customer) { create(:customer_record, name: "Juan Dela Cruz") }
      let(:provider) { create(:provider_profile) }

      it "delegates to Calendar::Event.enqueue! and returns the event" do
        result = described_class.run(:enqueue_customer, customer: customer, provider: provider)
        expect(result.ok?).to be true
        expect(result.payload).to be_a(Calendar::Event)
        expect(result.payload).to be_status_upcoming
        expect(result.payload.customer).to eq(customer)
      end
    end
  ```

- [ ] **Step 4: Run; confirm fail.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/tool_executor_spec.rb -e "enqueue_customer"
  ```

- [ ] **Step 5: Add ToolExecutor action.** After the last existing action in `tool_executor.rb`:
  ```ruby
        def enqueue_customer(customer:, provider:)
          event = Calendar::Event.enqueue!(customer: customer, provider: provider)
          Result.new(ok: true, payload: event)
        end
  ```

- [ ] **Step 6: Run; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/tool_executor_spec.rb -e "enqueue_customer"
  ```

- [ ] **Step 7: Write the agent spec.**

  Create `spec/ai_agents/assistant/ai/agents/queue_customer_agent_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Agents::QueueCustomerAgent do
    let!(:provider) { create(:provider_profile, name: "John Santos") }
    let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }

    describe "#advance — :resolving → :confirming (happy path)" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_queue_fields)
          .and_return(customer_name: "Juan", provider_name: "John")
      end

      it "resolves and asks for confirmation" do
        result = described_class.new.advance("queue Juan with John")
        expect(result[:reply]).to include("Juan Dela Cruz", "John Santos")
        expect(result[:agent_state][:state]).to eq(:confirming)
      end
    end

    describe "#advance — :confirming with yes" do
      let(:state) do
        {
          state:     :confirming,
          collected: { customer_name: "Juan", provider_name: "John" },
          customer:  { id: customer.id, code: customer.code, full_name: customer.full_name },
          provider:  { id: provider.id, full_name: provider.full_name }
        }
      end

      it "returns the enqueue_customer action with model objects" do
        result = described_class.new(state).advance("yes")
        expect(result[:action]).to eq(:enqueue_customer)
        expect(result[:params][:customer]).to eq(customer)
        expect(result[:params][:provider]).to eq(provider)
        expect(result[:done]).to be true
      end
    end

    describe "#advance — :confirming with no" do
      it "returns to :resolving" do
        state = { state: :confirming, collected: {}, customer: nil, provider: nil }
        result = described_class.new(state).advance("no")
        expect(result[:agent_state][:state]).to eq(:resolving)
      end
    end

    describe "#advance — ambiguous customer" do
      before do
        create(:customer_record, name: "Juan Reyes")
        allow(Assistant::AI::FieldExtractor).to receive(:extract_queue_fields)
          .and_return(customer_name: "Juan", provider_name: "John")
      end

      it "raises NeedsClarification" do
        expect {
          described_class.new.advance("queue Juan with John")
        }.to raise_error(Assistant::NeedsClarification, /which one|multiple/i)
      end
    end

    describe "#advance — missing provider" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_queue_fields)
          .and_return(customer_name: "Juan")
      end

      it "raises NeedsClarification asking for a provider" do
        expect {
          described_class.new.advance("queue Juan")
        }.to raise_error(Assistant::NeedsClarification, /provider|staff|which/i)
      end
    end

    describe "#advance — missing customer" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_queue_fields)
          .and_return(provider_name: "John")
      end

      it "raises NeedsClarification asking for a customer" do
        expect {
          described_class.new.advance("queue with John")
        }.to raise_error(Assistant::NeedsClarification, /customer|code|name/i)
      end
    end
  end
  ```

- [ ] **Step 8: Run; confirm fail.**

- [ ] **Step 9: Create the agent.**

  Create `app/domains/assistant/ai_agents/assistant/ai/agents/queue_customer_agent.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      module Agents
        class QueueCustomerAgent < Assistant::BaseAgent
          def advance(user_message)
            case @state
            when :resolving  then resolve_and_confirm(user_message)
            when :confirming then handle_confirmation(user_message)
            else
              raise "QueueCustomerAgent in unexpected state: #{@state.inspect}"
            end
          end

          private

          def resolve_and_confirm(user_message)
            @collected = FieldExtractor.extract_queue_fields(user_message)
            @customer  = resolve_customer
            @provider  = resolve_provider

            @state = :confirming
            { reply: confirmation_summary, agent_state: serialize }
          end

          def handle_confirmation(user_message)
            if affirmative?(user_message)
              @state = :done
              {
                action:  :enqueue_customer,
                params:  {
                  customer: Customer::Record.find(@customer[:id]),
                  provider: Provider::Profile.find(@provider[:id])
                },
                done:    true,
                summary: "#{@customer[:full_name]} queued with #{@provider[:full_name]}."
              }
            elsif negative?(user_message)
              @state = :resolving
              { reply: "Okay, what should I change?", agent_state: serialize }
            else
              { reply: "I didn't catch that — reply yes or no.", agent_state: serialize }
            end
          end

          def resolve_customer
            code = @collected[:customer_code].to_s.strip
            return resolve_customer_by_code(code) if code.present?

            name = @collected[:customer_name].to_s.strip
            raise NeedsClarification.new(reply: "Which customer? Give a code or a name.", agent_state: serialize) if name.empty?

            resolve_customer_by_name(name)
          end

          def resolve_customer_by_code(code)
            rec = Customer::Record.find_by(code: code)
            raise NeedsClarification.new(reply: "No customer with code #{code}.", agent_state: serialize) unless rec
            serialize_customer(rec)
          end

          def resolve_customer_by_name(name)
            results = Customer::Record.search(name).to_a
            case results.size
            when 0 then raise NeedsClarification.new(reply: "No customer matching '#{name}'.", agent_state: serialize)
            when 1 then serialize_customer(results.first)
            else
              raise NeedsClarification.new(
                reply:       "Which customer?\n" + results.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name} (#{r.code})" }.join("\n"),
                agent_state: serialize
              )
            end
          end

          def resolve_provider
            name = @collected[:provider_name].to_s.strip
            raise NeedsClarification.new(reply: "Which provider should they be queued with?", agent_state: serialize) if name.empty?

            results = Provider::Profile.search(name).to_a
            case results.size
            when 0 then raise NeedsClarification.new(reply: "No provider matching '#{name}'.", agent_state: serialize)
            when 1 then { id: results.first.id, full_name: results.first.full_name }
            else
              raise NeedsClarification.new(
                reply:       "Which provider?\n" + results.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name}" }.join("\n"),
                agent_state: serialize
              )
            end
          end

          def confirmation_summary
            <<~MSG.strip
              Please confirm:
                Queue #{@customer[:full_name]} (#{@customer[:code]})
                with #{@provider[:full_name]}

              Reply yes to add to the waiting list.
            MSG
          end

          def serialize_customer(record)
            { id: record.id, code: record.code, full_name: record.full_name }
          end

          def restore(state)
            @customer = state[:customer]
            @provider = state[:provider]
          end

          def extra_serialize
            { customer: @customer, provider: @provider }
          end
        end
      end
    end
  end
  ```

- [ ] **Step 10: Run; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/agents/queue_customer_agent_spec.rb
  ```
  Expected: 6 examples, 0 failures.

- [ ] **Step 11: Wire into Router::TASK_MAP.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/router.rb`. Add `queue_customer:` to the TASK_MAP hash:
  ```ruby
        TASK_MAP = {
          add_order:       Agents::AddOrderAgent,
          create_customer: Agents::CreateCustomerAgent,
          find_customer:   Agents::FindCustomerAgent,
          issue_invoice:   Agents::IssueInvoiceAgent,
          queue_customer:  Agents::QueueCustomerAgent,
          remove_order:    Agents::RemoveOrderAgent,
          update_customer: Agents::UpdateCustomerAgent,
          walk_in_session: Agents::WalkInSessionAgent
        }.freeze
  ```

- [ ] **Step 12: Update router spec's TASK_MAP assertion.** Add `queue_customer:` to the existing `.include(...)`.

- [ ] **Step 13: Run router spec.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/router_spec.rb
  ```

- [ ] **Step 14: Record cassette.**
  ```bash
  RERECORD_CASSETTES=1 with-rvm bin/rspec spec/ai_agents/assistant/ai/field_extractor_spec.rb -e "extract_queue_fields"
  ```
  Verify `spec/cassettes/assistant/ai/field_extractor/queue_customer.yml` exists. Re-run once if LLM is flaky.

- [ ] **Step 15: Verify autoload.**
  ```bash
  with-rvm bin/rails runner 'puts Assistant::AI::Agents::QueueCustomerAgent'
  ```

- [ ] **Step 16: Stage (DO NOT COMMIT).**

---

### Task 3: `FinishSessionAgent` — vertical slice (no `:confirming`)

Workflow: `:resolving → :done`. Per spec §3, FinishSession has NO confirmation step — finishing a session is unambiguous and immediate (mirror of `FindCustomerAgent` shape).

Extract `customer_code OR customer_name OR session_code` (one required) to locate the active `:in_session` event. Execute `:finish_session` action → `SessionOrchestrator.finish!` → transitions order to `:checking_out`.

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb` (add FinishSessionSchema + method)
- Modify: `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb` (add `#finish_session`)
- Modify: `app/domains/assistant/ai_agents/assistant/ai/router.rb` (add `finish_session:` to TASK_MAP — final 9-entry map)
- Create: `app/domains/assistant/ai_agents/assistant/ai/agents/finish_session_agent.rb`
- Create: `spec/ai_agents/assistant/ai/agents/finish_session_agent_spec.rb`
- Modify: `spec/ai_agents/assistant/ai/field_extractor_spec.rb` (append VCR spec)
- Modify: `spec/ai_agents/assistant/ai/tool_executor_spec.rb` (append unit spec)
- Modify: `spec/ai_agents/assistant/ai/router_spec.rb` (extend TASK_MAP assertion to 9 entries)

- [ ] **Step 1: Add FieldExtractor schema + method.**

  In `field_extractor.rb`, after `QueueCustomerSchema`:
  ```ruby
        class FinishSessionSchema < RubyLLM::Schema
          string :session_code,
            desc:        "Event/session code (queue_id, e.g. Q-XYZ) if explicitly mentioned.",
            description: "Event/session code (queue_id) if explicitly mentioned.",
            required: false
          string :customer_code,
            description: "Customer code (e.g. C-ABC) if mentioned.",
            required: false
          string :customer_name,
            description: "Customer name if neither session nor customer code is given.",
            required: false
        end
  ```

  Then after `extract_queue_fields`:
  ```ruby
        def self.extract_finish_fields(user_message)
          chat = RubyLLM.chat(
            model: "mistral-small-latest",
            provider: :mistral,
            assume_model_exists: true
          )
          chat.add_message(role: :system, content: <<~PROMPT)
            You extract fields from a request to FINISH an in-progress session
            at a salon/barbershop/spa. The user wants to end the current session
            for a customer.

            Extract:
              - session_code OR customer_code OR customer_name (one is required)
          PROMPT
          raw  = chat.with_schema(FinishSessionSchema).ask(user_message).content
          data = raw.is_a?(String) ? JSON.parse(raw) : raw
          data.transform_keys(&:to_sym)
        rescue JSON::ParserError
          {}
        end
  ```

- [ ] **Step 2: Append FieldExtractor VCR spec.**
  ```ruby
    describe ".extract_finish_fields (VCR — record manually)" do
      it "extracts customer code",
         vcr: { cassette_name: "assistant/ai/field_extractor/finish_session" } do
        result = described_class.extract_finish_fields("finish session for C-ABC123")
        expect(result[:customer_code]).to match(/C-?ABC123/i)
      end
    end
  ```

- [ ] **Step 3: Append ToolExecutor unit spec.**
  ```ruby
    describe "#finish_session" do
      let(:customer) { create(:customer_record) }
      let(:provider) { create(:provider_profile) }
      let(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }

      let!(:result) do
        Assistant::AI::SessionOrchestrator.start!(customer: customer, provider: provider, services: [service])
      end

      it "delegates to SessionOrchestrator.finish! and returns the payload" do
        action_result = described_class.run(:finish_session, event: result[:event])
        expect(action_result.ok?).to be true
        expect(action_result.payload[:event]).to be_status_occured
        expect(action_result.payload[:order].status.to_s).to eq("checking_out")
      end
    end
  ```

- [ ] **Step 4: Run; confirm fail.**

- [ ] **Step 5: Add ToolExecutor action.** After the last existing action:
  ```ruby
        def finish_session(event:)
          payload = SessionOrchestrator.finish!(event: event)
          Result.new(ok: true, payload: payload)
        end
  ```

- [ ] **Step 6: Run; confirm green.**

- [ ] **Step 7: Write the agent spec.**

  Create `spec/ai_agents/assistant/ai/agents/finish_session_agent_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Agents::FinishSessionAgent do
    let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }
    let!(:provider) { create(:provider_profile) }
    let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
    let!(:result)   { Assistant::AI::SessionOrchestrator.start!(customer: customer, provider: provider, services: [service]) }
    let(:event)     { result[:event] }

    describe "#advance — :resolving → :done (happy path)" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_finish_fields)
          .and_return(customer_code: customer.code)
      end

      it "resolves the active event and returns the finish_session action" do
        event  # build
        result = described_class.new.advance("finish session for #{customer.code}")
        expect(result[:done]).to be true
        expect(result[:action]).to eq(:finish_session)
        expect(result[:params][:event]).to eq(event)
      end
    end

    describe "#advance — no active in_session event" do
      let!(:other_customer) { create(:customer_record, name: "Maria") }

      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_finish_fields)
          .and_return(customer_code: other_customer.code)
      end

      it "raises NeedsClarification" do
        expect {
          described_class.new.advance("finish session for #{other_customer.code}")
        }.to raise_error(Assistant::NeedsClarification, /no.+session|not.+in/i)
      end
    end

    describe "#advance — missing all identifiers" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_finish_fields)
          .and_return({})
      end

      it "raises NeedsClarification" do
        expect {
          described_class.new.advance("finish")
        }.to raise_error(Assistant::NeedsClarification, /which|customer|session/i)
      end
    end

    describe "#advance — ambiguous customer name" do
      let!(:juan_reyes) { create(:customer_record, name: "Juan Reyes") }

      before do
        # Start a session for juan_reyes too so both have active events
        Assistant::AI::SessionOrchestrator.start!(customer: juan_reyes, provider: provider, services: [service])

        allow(Assistant::AI::FieldExtractor).to receive(:extract_finish_fields)
          .and_return(customer_name: "Juan")
      end

      it "raises NeedsClarification listing the matches" do
        event  # ensure the original session also exists
        expect {
          described_class.new.advance("finish session for Juan")
        }.to raise_error(Assistant::NeedsClarification, /which one|multiple/i)
      end
    end
  end
  ```

- [ ] **Step 8: Run; confirm fail.**

- [ ] **Step 9: Create the agent.**

  Create `app/domains/assistant/ai_agents/assistant/ai/agents/finish_session_agent.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      module Agents
        class FinishSessionAgent < Assistant::BaseAgent
          def advance(user_message)
            @collected = FieldExtractor.extract_finish_fields(user_message)
            event      = resolve_event

            @state = :done
            {
              action:  :finish_session,
              params:  { event: event },
              done:    true,
              summary: "Session finished for #{event.customer.full_name}."
            }
          end

          private

          def resolve_event
            return resolve_event_by_session_code if @collected[:session_code].present?
            return resolve_event_by_customer_code if @collected[:customer_code].present?
            return resolve_event_by_customer_name if @collected[:customer_name].present?

            raise NeedsClarification.new(
              reply:       "Which session? Give a customer code, name, or session code.",
              agent_state: serialize
            )
          end

          def resolve_event_by_session_code
            event = Calendar::Event.find_by_hashid(@collected[:session_code])
            unless event && event.status_in_session?
              raise NeedsClarification.new(
                reply:       "No active session matching #{@collected[:session_code]}.",
                agent_state: serialize
              )
            end
            event
          end

          def resolve_event_by_customer_code
            customer = Customer::Record.find_by(code: @collected[:customer_code])
            unless customer
              raise NeedsClarification.new(
                reply:       "No customer with code #{@collected[:customer_code]}.",
                agent_state: serialize
              )
            end
            in_session_for(customer)
          end

          def resolve_event_by_customer_name
            results = Customer::Record.search(@collected[:customer_name]).to_a
            case results.size
            when 0
              raise NeedsClarification.new(
                reply:       "No customer matching '#{@collected[:customer_name]}'.",
                agent_state: serialize
              )
            when 1
              in_session_for(results.first)
            else
              raise_ambiguous_customer(results)
            end
          end

          def in_session_for(customer)
            event = Calendar::Event
                      .where(customer: customer, status: :in_session)
                      .order(starts_at: :desc)
                      .first
            unless event
              raise NeedsClarification.new(
                reply:       "No active session for #{customer.full_name} — they may not be in session.",
                agent_state: serialize
              )
            end
            event
          end

          def raise_ambiguous_customer(records)
            lines = records.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name} (#{r.code})" }
            raise NeedsClarification.new(
              reply:       "Which one?\n#{lines.join("\n")}",
              agent_state: serialize
            )
          end
        end
      end
    end
  end
  ```

- [ ] **Step 10: Run; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/agents/finish_session_agent_spec.rb
  ```
  Expected: 4 examples, 0 failures.

- [ ] **Step 11: Wire into Router::TASK_MAP (final 9-entry map).**

  Edit `app/domains/assistant/ai_agents/assistant/ai/router.rb`:
  ```ruby
        TASK_MAP = {
          add_order:       Agents::AddOrderAgent,
          create_customer: Agents::CreateCustomerAgent,
          find_customer:   Agents::FindCustomerAgent,
          finish_session:  Agents::FinishSessionAgent,
          issue_invoice:   Agents::IssueInvoiceAgent,
          queue_customer:  Agents::QueueCustomerAgent,
          remove_order:    Agents::RemoveOrderAgent,
          update_customer: Agents::UpdateCustomerAgent,
          walk_in_session: Agents::WalkInSessionAgent
        }.freeze
  ```

- [ ] **Step 12: Update router spec.** Final `.include(...)` should have all 9 entries.

- [ ] **Step 13: Run router spec.**

- [ ] **Step 14: Record cassette.**
  ```bash
  RERECORD_CASSETTES=1 with-rvm bin/rspec spec/ai_agents/assistant/ai/field_extractor_spec.rb -e "extract_finish_fields"
  ```

- [ ] **Step 15: Verify autoload.**
  ```bash
  with-rvm bin/rails runner 'puts Assistant::AI::Agents::FinishSessionAgent'
  ```

- [ ] **Step 16: Run the FULL Plan 3 spec suite.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai spec/models/calendar/event_enqueue_spec.rb
  ```
  Expected: all examples pass (cumulative count from Plans 1+2+3).

- [ ] **Step 17: Stage (DO NOT COMMIT).**

---

## Closing checklist

After all tasks above are complete, verify:

- [ ] `Router::TASK_MAP` has **9 entries** — all single-intent agents wired.
- [ ] `with-rvm bin/rspec spec/ai_agents/assistant/ai` runs green (cassettes recorded).
- [ ] `with-rvm bin/rspec spec/models/calendar` runs green (new `event_enqueue_spec.rb`).
- [ ] `with-rvm bin/rspec spec/ai_agents/customer spec/ai_agents/calendar spec/ai_agents/commerce spec/ai_agents/provider spec/ai_agents/assistant` baseline unchanged (no v1 regressions).
- [ ] Two new VCR cassettes are in place: `queue_customer.yml`, `finish_session.yml`.
- [ ] No production org has `care_connect_v2_enabled: true`. Plan 3 completes the v2 single-intent surface; rollout is Phase 8 (separate workstream).

## Out of scope for Plan 3

- Planner / multi-intent / `advance_with_params` overrides (Plan 4 — Phase 6).
- Embedding centroid retraining (Phase 7).
- Production rollout, FB Messenger migration, v1 sunset (Phases 8-9).
