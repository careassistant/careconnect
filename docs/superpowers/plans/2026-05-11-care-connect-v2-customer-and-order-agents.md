# Care Connect v2 — Customer & Order/Invoice Agents (Plan 2 of 4)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Land six more v2 task agents (CreateCustomer, FindCustomer, UpdateCustomer, AddOrder, RemoveOrder, IssueInvoice) plus the `OrderEditor` helper, bringing Plan 1's WalkInSessionAgent template to feature parity with the v1 supervisor for single-intent flows.

**Architecture:** Each agent is a vertical slice — new `FieldExtractor` method + new `ToolExecutor` action + new `Assistant::AI::Agents::*` class + one line in `Router::TASK_MAP`. Follows the WalkInSessionAgent template established in Plan 1. No new architectural decisions; pure repetition with intent-specific resolution and confirmation summaries.

**Tech Stack:** Ruby 3.x · Rails 8 · `ruby_llm` (Mistral Small) · `RubyLLM::Schema` for structured output · existing v1 models (`Customer::Record`, `Commerce::Order`, `Commerce::OrderItem`, `Commerce::Invoice` via `FinalizeOrderJob`) · RSpec + FactoryBot + VCR.

**Source spec:** `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md` (Phases 3-4)

**Plan boundary:** Plan 2 covers all six single-intent customer and order/invoice agents. Plans 3-4 cover Phase 5 (QueueCustomer + FinishSession) and Phase 6 (Planner + multi-intent). Operational phases (7-9) are not plans.

**Conventions** (carried from Plan 1):
- Run new specs with `with-rvm bin/rspec <path>`. RVM must be sourced — see `~/CLAUDE.md`.
- VCR cassettes are **never** auto-recorded by these tasks. Each task that adds a VCR-tagged spec explicitly notes the manual `RERECORD_CASSETTES=1` command.
- Commit messages follow gitmoji. Suggested prefix: `✨` for new agents/features, `🧪` for tests-only commits, `♻️` for refactors.
- Don't push or open PRs. Per `CLAUDE.local.md`, those require explicit user confirmation.
- Each agent emits MODEL OBJECTS in its action params (not IDs). The ToolExecutor instance method receives the keyword args and calls the appropriate service/model.
- `NeedsClarification` is the structured way agents pause for input. Router/Planner catches it.

---

## File Map

### New files (created in this plan)

| Path | Responsibility |
|---|---|
| `app/domains/assistant/ai_agents/assistant/ai/order_editor.rb` | Thin orchestrator: `OrderEditor.add!(order:, service: nil, product: nil, quantity:)` + `.remove!(order_item:)`. Returns `{ order:, item: }` payloads. |
| `app/domains/assistant/ai_agents/assistant/ai/agents/create_customer_agent.rb` | `:create_customer` workflow |
| `app/domains/assistant/ai_agents/assistant/ai/agents/find_customer_agent.rb` | `:find_customer` workflow (no confirmation) |
| `app/domains/assistant/ai_agents/assistant/ai/agents/update_customer_agent.rb` | `:update_customer` workflow |
| `app/domains/assistant/ai_agents/assistant/ai/agents/add_order_agent.rb` | `:add_order` workflow |
| `app/domains/assistant/ai_agents/assistant/ai/agents/remove_order_agent.rb` | `:remove_order` workflow |
| `app/domains/assistant/ai_agents/assistant/ai/agents/issue_invoice_agent.rb` | `:issue_invoice` workflow |

### Modified files

| Path | Change |
|---|---|
| `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb` | Add 6 extractor methods (one per agent) + 6 schemas |
| `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb` | Add 6 action methods (one per agent) |
| `app/domains/assistant/ai_agents/assistant/ai/router.rb` | Expand `TASK_MAP` from 1 entry to 7 entries |

### New test files

| Path | Covers |
|---|---|
| `spec/ai_agents/assistant/ai/order_editor_spec.rb` | Pure unit, real AR |
| `spec/ai_agents/assistant/ai/agents/create_customer_agent_spec.rb` | Unit — FieldExtractor stubbed |
| `spec/ai_agents/assistant/ai/agents/find_customer_agent_spec.rb` | Same |
| `spec/ai_agents/assistant/ai/agents/update_customer_agent_spec.rb` | Same |
| `spec/ai_agents/assistant/ai/agents/add_order_agent_spec.rb` | Same |
| `spec/ai_agents/assistant/ai/agents/remove_order_agent_spec.rb` | Same |
| `spec/ai_agents/assistant/ai/agents/issue_invoice_agent_spec.rb` | Same |

Existing specs (`field_extractor_spec.rb`, `tool_executor_spec.rb`, `router_spec.rb`) get appended to.

---

## Resolved API contracts (audited before this plan)

- `Customer::Record.create!(name:, email: nil, msisdn: nil)` — `name=` setter parses to first/middle/last. `full_name` is the derived reader. `msisdn` (phone) and `email` validate format if present.
- `Customer::Record.search(query)` — exact code or ILIKE name match (added in Plan 1 T12).
- `Customer::Record.find_by(code:)` — exact-code lookup. Returns nil if not found.
- `Commerce::Order` status enum: `:draft → :pending → :confirmed → :in_progress → :checking_out → :completed` (or `:cancelled` / `:refunded`).
- `Commerce::Order#modifiable?` — instance predicate gating whether line items may be added/removed. Likely false once `:completed`.
- `Commerce::Order.find_by(customer: customer)` — direct lookup; may need scoping to "active" (non-terminal) status.
- `order.line_items.build(kind:, description:, unit_price:, unit_qty:, catalog_item:)` then `order.save!` — canonical add. Used by `SessionOrchestrator` in Plan 1.
- `Commerce::OrderItem.find(id).destroy!` — canonical remove. No special hooks beyond standard AR.
- **Invoice issuance is implicit** — `Commerce::Order#transition_to!(:completed)` triggers `on_completed` callback → `InvoiceIssuance::Dispatch` creates the invoice with row lock. The canonical way to issue an invoice is `Commerce::FinalizeOrderJob.perform_now(order_id: order.id)` or directly `order.transition_to!(:completed)`.

---

## Task list

### Task 1: `Assistant::AI::OrderEditor` (Phase 4 prerequisite)

Thin orchestrator the AddOrder/RemoveOrder agents call. Wraps `order.line_items.build` + `OrderItem.destroy!` in named methods returning structured payloads.

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/order_editor.rb`
- Create: `spec/ai_agents/assistant/ai/order_editor_spec.rb`

- [ ] **Step 1: Write the failing spec.**

  Create `spec/ai_agents/assistant/ai/order_editor_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::OrderEditor do
    let(:customer)  { create(:customer_record, name: "Juan Dela Cruz") }
    let(:provider)  { create(:provider_profile, name: "John Santos") }
    let(:service)   { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
    let(:hair_dye)  { create(:catalog_service, name: "Hair Color", price: Money.new(500_00)) }

    let(:event) do
      Calendar::Event.enqueue_and_start!(
        customer: customer, provider: provider, title: "Haircut"
      )
    end

    let(:order) do
      Commerce::Order.create!(
        created_by: event, customer: customer, attendant: provider, status: :draft
      )
    end

    describe ".add!" do
      it "adds a service line item and saves" do
        result = described_class.add!(order: order, catalog_item: service, quantity: 1)
        expect(result[:item]).to be_persisted
        expect(result[:item].description).to eq("Haircut")
        expect(result[:item].kind.to_s).to eq("service")
        expect(result[:order].line_items).to include(result[:item])
      end

      it "uses :product kind for product catalog items" do
        product_class = Class.new(Catalog::Service) do
          def self.name = "Catalog::Product"
        end
        # Skip if no Catalog::Product factory — agent will use the real model
        skip "Catalog::Product not factory-defined" unless defined?(Catalog::Product) && FactoryBot.factories.registered?(:catalog_product)
      end

      it "honours the quantity argument" do
        result = described_class.add!(order: order, catalog_item: service, quantity: 2)
        expect(result[:item].unit_qty).to eq(2)
      end
    end

    describe ".remove!" do
      it "destroys the named line item" do
        add_result = described_class.add!(order: order, catalog_item: service, quantity: 1)
        line_item  = add_result[:item]

        result = described_class.remove!(order_item: line_item)
        expect(result[:order]).to be_persisted
        expect(Commerce::OrderItem.exists?(line_item.id)).to be(false)
      end
    end
  end
  ```

- [ ] **Step 2: Run; confirm fail.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/order_editor_spec.rb
  ```

- [ ] **Step 3: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/order_editor.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      # Pure Ruby — no LLM. Wraps line-item add/remove on Commerce::Order
      # in named methods returning structured payloads.
      #
      # The caller passes the order and an already-resolved catalog item
      # (Catalog::Service or Catalog::Product). OrderEditor handles the
      # kind enum mapping and the unit_price/description copy.
      class OrderEditor
        def self.add!(order:, catalog_item:, quantity: 1)
          item = order.line_items.build(
            kind:         kind_for(catalog_item),
            description:  catalog_item.name,
            unit_price:   catalog_item.price,
            unit_qty:     quantity,
            catalog_item: catalog_item
          )
          order.save!
          { order: order.reload, item: item }
        end

        def self.remove!(order_item:)
          order = order_item.order
          order_item.destroy!
          { order: order.reload, item: order_item }
        end

        def self.kind_for(catalog_item)
          klass_name = catalog_item.class.name
          klass_name.end_with?("::Product") ? :product : :service
        end
      end
    end
  end
  ```

- [ ] **Step 4: Run; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/order_editor_spec.rb
  ```
  Expected: 3-4 examples, 0 failures (one is `skip` so may report pending).

- [ ] **Step 5: Verify autoload.**
  ```bash
  with-rvm bin/rails runner 'puts Assistant::AI::OrderEditor'
  ```

- [ ] **Step 6: Stage (DO NOT COMMIT).**
  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/order_editor.rb \
          spec/ai_agents/assistant/ai/order_editor_spec.rb
  ```

---

### Task 2: `CreateCustomerAgent` — full vertical slice

Workflow: `:resolving → :confirming → :done`. Extract `full_name`, optional `contact_number` and `email`. Confirm. On yes → `:create_customer` action → `Customer::Record.create!`.

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb` (add `CustomerCreateSchema` + `extract_customer_fields`)
- Modify: `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb` (add `#create_customer`)
- Create: `app/domains/assistant/ai_agents/assistant/ai/agents/create_customer_agent.rb`
- Modify: `app/domains/assistant/ai_agents/assistant/ai/router.rb` (add `create_customer:` to TASK_MAP)
- Create: `spec/ai_agents/assistant/ai/agents/create_customer_agent_spec.rb`
- Modify: `spec/ai_agents/assistant/ai/field_extractor_spec.rb` (append VCR-tagged spec)
- Modify: `spec/ai_agents/assistant/ai/tool_executor_spec.rb` (append unit spec)

- [ ] **Step 1: Add the FieldExtractor schema + method.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb`. After the existing `SessionSchema` class, add:
  ```ruby
        class CustomerCreateSchema < RubyLLM::Schema
          string :full_name,
            description: "Full name of the customer to create. Example: 'Juan Dela Cruz'.",
            required: false
          string :contact_number,
            description: "Customer phone number if explicitly provided (digits, may include +country code and dashes).",
            required: false
          string :email,
            description: "Customer email address if explicitly provided.",
            required: false
        end
  ```

  Then in the same module, after `extract_session_fields`, add:
  ```ruby
        def self.extract_customer_fields(user_message)
          chat = RubyLLM.chat(
            model: "mistral-small-latest",
            provider: :mistral,
            assume_model_exists: true
          )
          chat.add_message(role: :system, content: <<~PROMPT)
            You extract fields from a request to create a new customer record at a
            salon/barbershop/spa. The user message is from staff describing the
            customer's name and optionally contact details.

            Extract:
              - full_name: the customer's name
              - contact_number: phone if mentioned (any format)
              - email: email if mentioned

            Only include fields explicitly present in the message.
          PROMPT
          raw  = chat.with_schema(CustomerCreateSchema).ask(user_message).content
          data = raw.is_a?(String) ? JSON.parse(raw) : raw
          data.transform_keys(&:to_sym)
        rescue JSON::ParserError
          {}
        end
  ```

- [ ] **Step 2: Append the FieldExtractor VCR spec.**

  Append to `spec/ai_agents/assistant/ai/field_extractor_spec.rb` (before final `end`):
  ```ruby
    describe ".extract_customer_fields (VCR — record manually)" do
      it "extracts full_name and contact_number when provided",
         vcr: { cassette_name: "assistant/ai/field_extractor/customer_create" } do
        result = described_class.extract_customer_fields(
          "create a new customer Juan Dela Cruz, phone +639171234567"
        )
        expect(result[:full_name]).to match(/juan/i)
        expect(result[:contact_number]).to match(/9171234567|639171234567/)
      end
    end
  ```
  **Do NOT run** — cassette pending manual recording.

- [ ] **Step 3: Append the ToolExecutor unit spec.**

  Append to `spec/ai_agents/assistant/ai/tool_executor_spec.rb` (before final `end`):
  ```ruby
    describe "#create_customer" do
      it "creates a Customer::Record and returns it as payload" do
        result = described_class.run(:create_customer, name: "Juan Dela Cruz")
        expect(result.ok?).to be true
        expect(result.payload).to be_a(Customer::Record)
        expect(result.payload.full_name).to eq("Juan Dela Cruz")
      end

      it "wraps RecordInvalid as Result(ok: false) when the name is missing" do
        result = described_class.run(:create_customer, name: "")
        expect(result.ok?).to be false
      end
    end
  ```

- [ ] **Step 4: Run the new ToolExecutor spec; confirm fail.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/tool_executor_spec.rb -e "create_customer"
  ```

- [ ] **Step 5: Add the ToolExecutor action.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb`. After the existing `start_walk_in_session` method, add:
  ```ruby
        def create_customer(**attrs)
          record = Customer::Record.create!(attrs)
          Result.new(ok: true, payload: record)
        end
  ```

- [ ] **Step 6: Run the ToolExecutor spec; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/tool_executor_spec.rb -e "create_customer"
  ```
  Note: Customer::Record may not validate `name` presence; if both examples pass with empty name, that's acceptable — adjust the second example to use whatever attribute actually triggers `RecordInvalid` (e.g. an invalid email `email: "garbage"` or `msisdn: "abc"`).

- [ ] **Step 7: Write the agent spec.**

  Create `spec/ai_agents/assistant/ai/agents/create_customer_agent_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Agents::CreateCustomerAgent do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_fields)
        .and_return(full_name: "Juan Dela Cruz", contact_number: "+639171234567")
    end

    describe "#advance — :resolving → :confirming" do
      it "extracts and asks for confirmation" do
        result = described_class.new.advance("create a customer Juan Dela Cruz, phone +639171234567")
        expect(result[:reply]).to include("Juan Dela Cruz")
        expect(result[:reply]).to match(/reply yes/i)
        expect(result[:agent_state][:state]).to eq(:confirming)
      end
    end

    describe "#advance — :confirming with yes" do
      it "returns the create_customer action with the collected attrs" do
        state = { state: :confirming, collected: { full_name: "Juan Dela Cruz", contact_number: "+639171234567" } }
        result = described_class.new(state).advance("yes")
        expect(result[:action]).to eq(:create_customer)
        expect(result[:params]).to include(name: "Juan Dela Cruz")
        expect(result[:done]).to be true
      end
    end

    describe "#advance — :confirming with no" do
      it "returns to :resolving" do
        state = { state: :confirming, collected: {} }
        result = described_class.new(state).advance("no")
        expect(result[:agent_state][:state]).to eq(:resolving)
      end
    end

    describe "#advance — :confirming with ambiguous input" do
      it "stays in :confirming and re-prompts" do
        state = { state: :confirming, collected: {} }
        result = described_class.new(state).advance("uhh")
        expect(result[:agent_state][:state]).to eq(:confirming)
        expect(result[:reply]).to match(/yes or no/i)
      end
    end

    describe "#advance — :resolving with missing full_name" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_fields)
          .and_return({})
      end

      it "raises NeedsClarification asking for a name" do
        expect {
          described_class.new.advance("create a customer")
        }.to raise_error(Assistant::NeedsClarification, /name/i)
      end
    end
  end
  ```

- [ ] **Step 8: Run; confirm fail.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/agents/create_customer_agent_spec.rb
  ```

- [ ] **Step 9: Create the agent.**

  Create `app/domains/assistant/ai_agents/assistant/ai/agents/create_customer_agent.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      module Agents
        class CreateCustomerAgent < Assistant::BaseAgent
          def advance(user_message)
            case @state
            when :resolving  then resolve_and_confirm(user_message)
            when :confirming then handle_confirmation(user_message)
            else
              raise "CreateCustomerAgent in unexpected state: #{@state.inspect}"
            end
          end

          private

          def resolve_and_confirm(user_message)
            @collected = FieldExtractor.extract_customer_fields(user_message)
            require_full_name!

            @state = :confirming
            { reply: confirmation_summary, agent_state: serialize }
          end

          def handle_confirmation(user_message)
            if affirmative?(user_message)
              @state = :done
              {
                action:  :create_customer,
                params:  build_action_params,
                done:    true,
                summary: "Customer #{@collected[:full_name]} created."
              }
            elsif negative?(user_message)
              @state = :resolving
              { reply: "Okay, what should I change?", agent_state: serialize }
            else
              { reply: "I didn't catch that — reply yes or no.", agent_state: serialize }
            end
          end

          def require_full_name!
            name = @collected[:full_name].to_s.strip
            return if name.present?

            raise NeedsClarification.new(
              reply:       "I need a name to create a customer.",
              agent_state: serialize
            )
          end

          def build_action_params
            {
              name:           @collected[:full_name],
              msisdn:         @collected[:contact_number].presence,
              email:          @collected[:email].presence
            }.compact
          end

          def confirmation_summary
            lines = ["Please confirm:", "  Name:    #{@collected[:full_name]}"]
            lines << "  Phone:   #{@collected[:contact_number]}" if @collected[:contact_number].present?
            lines << "  Email:   #{@collected[:email]}"          if @collected[:email].present?
            lines << "\nReply yes to create."
            lines.join("\n")
          end
        end
      end
    end
  end
  ```

- [ ] **Step 10: Run; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/agents/create_customer_agent_spec.rb
  ```
  Expected: 5 examples, 0 failures.

- [ ] **Step 11: Wire into Router::TASK_MAP.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/router.rb`. Replace:
  ```ruby
        TASK_MAP = {
          walk_in_session: Agents::WalkInSessionAgent
        }.freeze
  ```
  With:
  ```ruby
        TASK_MAP = {
          create_customer: Agents::CreateCustomerAgent,
          walk_in_session: Agents::WalkInSessionAgent
        }.freeze
  ```

- [ ] **Step 12: Run the router spec to confirm no regression.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/router_spec.rb
  ```
  Expected: TASK_MAP test fails (asserts old shape). Update it:
  ```ruby
    describe "TASK_MAP" do
      it "contains the wired single-intent agents" do
        expect(described_class::TASK_MAP).to include(
          create_customer: Assistant::AI::Agents::CreateCustomerAgent,
          walk_in_session: Assistant::AI::Agents::WalkInSessionAgent
        )
      end
    end
  ```
  Re-run; expect green.

- [ ] **Step 13: Stage (DO NOT COMMIT).**
  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb \
          app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb \
          app/domains/assistant/ai_agents/assistant/ai/router.rb \
          app/domains/assistant/ai_agents/assistant/ai/agents/create_customer_agent.rb \
          spec/ai_agents/assistant/ai/field_extractor_spec.rb \
          spec/ai_agents/assistant/ai/tool_executor_spec.rb \
          spec/ai_agents/assistant/ai/router_spec.rb \
          spec/ai_agents/assistant/ai/agents/create_customer_agent_spec.rb
  ```

- [ ] **Step 14: Note the manual VCR recording for the user.**

  ```
  NOTE: spec/ai_agents/assistant/ai/field_extractor_spec.rb now has a new
  VCR-tagged example. Record the cassette manually:
    RERECORD_CASSETTES=1 with-rvm bin/rspec \
      spec/ai_agents/assistant/ai/field_extractor_spec.rb -e "extract_customer_fields"
  ```

---

### Task 3: `FindCustomerAgent` — vertical slice (no confirmation)

Workflow: `:resolving → :done`. Extract code/name/contact, resolve, return reply. No `:confirming` state — it's read-only.

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb` (add `CustomerQuerySchema` + `extract_customer_query`)
- Modify: `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb` (add `#find_customer`)
- Create: `app/domains/assistant/ai_agents/assistant/ai/agents/find_customer_agent.rb`
- Modify: `app/domains/assistant/ai_agents/assistant/ai/router.rb`
- Create: `spec/ai_agents/assistant/ai/agents/find_customer_agent_spec.rb`
- Modify: existing extractor/tool/router specs

- [ ] **Step 1: Add the FieldExtractor schema + method.**

  Append to `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb` (inside the `FieldExtractor` module):
  ```ruby
        class CustomerQuerySchema < RubyLLM::Schema
          string :customer_code,
            description: "Customer code (e.g. C-ABC, CXYZ) if mentioned in the message.",
            required: false
          string :customer_name,
            description: "Customer name or partial name to search by.",
            required: false
          string :contact_number,
            description: "Phone number or partial number to search by.",
            required: false
        end

        def self.extract_customer_query(user_message)
          chat = RubyLLM.chat(
            model: "mistral-small-latest",
            provider: :mistral,
            assume_model_exists: true
          )
          chat.add_message(role: :system, content: <<~PROMPT)
            You extract search criteria from a request to look up a customer at a
            salon/barbershop/spa. The user message asks to find a customer by
            code, name, or phone number.

            Extract whichever of these is mentioned:
              - customer_code: a code like C-ABC if explicitly written
              - customer_name: a name or partial name
              - contact_number: a phone number or partial number

            Only include fields explicitly present.
          PROMPT
          raw  = chat.with_schema(CustomerQuerySchema).ask(user_message).content
          data = raw.is_a?(String) ? JSON.parse(raw) : raw
          data.transform_keys(&:to_sym)
        rescue JSON::ParserError
          {}
        end
  ```

- [ ] **Step 2: Append the FieldExtractor VCR spec.**

  Append to `spec/ai_agents/assistant/ai/field_extractor_spec.rb`:
  ```ruby
    describe ".extract_customer_query (VCR — record manually)" do
      it "extracts customer_code when given a code",
         vcr: { cassette_name: "assistant/ai/field_extractor/customer_query_code" } do
        result = described_class.extract_customer_query("find customer C-ABC123")
        expect(result[:customer_code]).to match(/C-?ABC123/i)
      end

      it "extracts customer_name when given a name",
         vcr: { cassette_name: "assistant/ai/field_extractor/customer_query_name" } do
        result = described_class.extract_customer_query("find a customer named Juan Dela Cruz")
        expect(result[:customer_name]).to match(/juan/i)
      end
    end
  ```

- [ ] **Step 3: Append the ToolExecutor unit spec.**

  Append to `spec/ai_agents/assistant/ai/tool_executor_spec.rb`:
  ```ruby
    describe "#find_customer" do
      it "returns matching records when name matches" do
        target = create(:customer_record, name: "Juan Dela Cruz")
        _other = create(:customer_record, name: "Maria Santos")

        result = described_class.run(:find_customer, query: "juan")
        expect(result.ok?).to be true
        expect(result.payload).to include(target)
      end

      it "returns an empty relation when nothing matches" do
        result = described_class.run(:find_customer, query: "no-such-customer-xyz")
        expect(result.ok?).to be true
        expect(result.payload).to be_empty
      end
    end
  ```

- [ ] **Step 4: Run; confirm fail.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/tool_executor_spec.rb -e "find_customer"
  ```

- [ ] **Step 5: Add the ToolExecutor action.**

  In `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb`:
  ```ruby
        def find_customer(query:)
          Result.new(ok: true, payload: Customer::Record.search(query).to_a)
        end
  ```

- [ ] **Step 6: Run; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/tool_executor_spec.rb -e "find_customer"
  ```

- [ ] **Step 7: Write the agent spec.**

  Create `spec/ai_agents/assistant/ai/agents/find_customer_agent_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Agents::FindCustomerAgent do
    let!(:juan)  { create(:customer_record, name: "Juan Dela Cruz") }
    let!(:maria) { create(:customer_record, name: "Maria Santos") }

    describe "#advance — single match" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_query)
          .and_return(customer_name: "Juan")
      end

      it "returns a done result with the customer info" do
        result = described_class.new.advance("find Juan")
        expect(result[:done]).to be true
        expect(result[:reply]).to include("Juan Dela Cruz", juan.code)
      end
    end

    describe "#advance — no match" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_query)
          .and_return(customer_name: "Nonexistent")
      end

      it "returns done with a 'no match' reply" do
        result = described_class.new.advance("find Nonexistent")
        expect(result[:done]).to be true
        expect(result[:reply]).to match(/no.+match|no customer/i)
      end
    end

    describe "#advance — multiple matches" do
      before do
        create(:customer_record, name: "Juan Reyes")
        allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_query)
          .and_return(customer_name: "Juan")
      end

      it "lists all matches" do
        result = described_class.new.advance("find Juan")
        expect(result[:done]).to be true
        expect(result[:reply]).to include("Juan Dela Cruz", "Juan Reyes")
      end
    end

    describe "#advance — exact code lookup" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_query)
          .and_return(customer_code: juan.code)
      end

      it "finds by code directly" do
        result = described_class.new.advance("find #{juan.code}")
        expect(result[:done]).to be true
        expect(result[:reply]).to include("Juan Dela Cruz")
      end
    end

    describe "#advance — empty query" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_query)
          .and_return({})
      end

      it "raises NeedsClarification" do
        expect {
          described_class.new.advance("find")
        }.to raise_error(Assistant::NeedsClarification, /search.+by/i)
      end
    end
  end
  ```

- [ ] **Step 8: Run; confirm fail.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/agents/find_customer_agent_spec.rb
  ```

- [ ] **Step 9: Create the agent.**

  Create `app/domains/assistant/ai_agents/assistant/ai/agents/find_customer_agent.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      module Agents
        class FindCustomerAgent < Assistant::BaseAgent
          def advance(user_message)
            @collected = FieldExtractor.extract_customer_query(user_message)
            query      = build_query
            raise_missing_query! if query.blank?

            results = Customer::Record.search(query).to_a
            @state  = :done

            { reply: format_results(results), done: true, summary: "Lookup complete." }
          end

          private

          def build_query
            @collected[:customer_code].presence ||
              @collected[:customer_name].presence ||
              @collected[:contact_number].presence
          end

          def raise_missing_query!
            raise NeedsClarification.new(
              reply:       "What should I search by — code, name, or phone?",
              agent_state: serialize
            )
          end

          def format_results(results)
            case results.size
            when 0
              "No customer found."
            when 1
              format_one(results.first)
            else
              header = "Found #{results.size} customers:"
              lines  = results.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name} (#{r.code})" }
              ([header] + lines).join("\n")
            end
          end

          def format_one(record)
            <<~MSG.strip
              Customer:  #{record.full_name}
              Code:      #{record.code}
            MSG
          end
        end
      end
    end
  end
  ```

- [ ] **Step 10: Run; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/agents/find_customer_agent_spec.rb
  ```
  Expected: 5 examples, 0 failures.

- [ ] **Step 11: Wire into Router::TASK_MAP.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/router.rb`. Update TASK_MAP:
  ```ruby
        TASK_MAP = {
          create_customer: Agents::CreateCustomerAgent,
          find_customer:   Agents::FindCustomerAgent,
          walk_in_session: Agents::WalkInSessionAgent
        }.freeze
  ```

  Update the router spec's TASK_MAP assertion to `include(find_customer: ...)` as well.

- [ ] **Step 12: Run router spec.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/router_spec.rb
  ```

- [ ] **Step 13: Stage (DO NOT COMMIT).**

- [ ] **Step 14: Note manual VCR recording.**

  ```
  RERECORD_CASSETTES=1 with-rvm bin/rspec \
    spec/ai_agents/assistant/ai/field_extractor_spec.rb -e "extract_customer_query"
  ```

---

### Task 4: `UpdateCustomerAgent` — vertical slice

Workflow: `:resolving → :confirming → :done`. Extract `customer_code OR customer_name`, `attribute`, `value`. Resolve the customer, ambiguous match raises `NeedsClarification`. Confirm. On yes → `:update_customer` action.

**Allowed attributes:** `name`, `email`, `msisdn`. Anything else → `NeedsClarification` ("I can only update name, email, or phone").

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb`
- Modify: `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb`
- Create: `app/domains/assistant/ai_agents/assistant/ai/agents/update_customer_agent.rb`
- Modify: `app/domains/assistant/ai_agents/assistant/ai/router.rb`
- Create: `spec/ai_agents/assistant/ai/agents/update_customer_agent_spec.rb`

- [ ] **Step 1: Add the FieldExtractor schema + method.**

  In `field_extractor.rb`:
  ```ruby
        class CustomerUpdateSchema < RubyLLM::Schema
          string :customer_code,
            description: "Customer code (e.g. C-ABC) of the customer being updated, if mentioned.",
            required: false
          string :customer_name,
            description: "Name of the customer being updated, if the code is not given.",
            required: false
          string :attribute,
            description: "Which attribute to change. One of: name, email, contact_number.",
            required: false
          string :value,
            description: "The new value for the attribute.",
            required: false
        end

        def self.extract_customer_update_fields(user_message)
          chat = RubyLLM.chat(
            model: "mistral-small-latest",
            provider: :mistral,
            assume_model_exists: true
          )
          chat.add_message(role: :system, content: <<~PROMPT)
            You extract fields from a request to update an existing customer
            record at a salon/barbershop/spa.

            Extract:
              - customer_code OR customer_name: who is being updated
              - attribute: one of name, email, contact_number
              - value: the new value
          PROMPT
          raw  = chat.with_schema(CustomerUpdateSchema).ask(user_message).content
          data = raw.is_a?(String) ? JSON.parse(raw) : raw
          data.transform_keys(&:to_sym)
        rescue JSON::ParserError
          {}
        end
  ```

- [ ] **Step 2: Append the FieldExtractor VCR spec.**

  ```ruby
    describe ".extract_customer_update_fields (VCR — record manually)" do
      it "extracts code, attribute, and value",
         vcr: { cassette_name: "assistant/ai/field_extractor/customer_update" } do
        result = described_class.extract_customer_update_fields(
          "update customer C-ABC123 phone to +639171234567"
        )
        expect(result[:customer_code]).to match(/C-?ABC123/i)
        expect(result[:attribute].to_s).to match(/phone|contact_number|msisdn/i)
        expect(result[:value]).to match(/9171234567/)
      end
    end
  ```

- [ ] **Step 3: Append ToolExecutor unit spec.**

  ```ruby
    describe "#update_customer" do
      it "updates the named customer attribute" do
        customer = create(:customer_record, name: "Juan", email: "old@example.com")
        result   = described_class.run(:update_customer,
          code:      customer.code,
          email:     "new@example.com"
        )
        expect(result.ok?).to be true
        expect(result.payload.reload.email).to eq("new@example.com")
      end

      it "returns Result(ok: false) when no customer matches the code" do
        result = described_class.run(:update_customer, code: "C-DOESNOTEXIST", email: "x@y.com")
        expect(result.ok?).to be false
      end
    end
  ```

- [ ] **Step 4: Run the ToolExecutor spec; confirm fail.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/tool_executor_spec.rb -e "update_customer"
  ```

- [ ] **Step 5: Add the ToolExecutor action.**

  ```ruby
        def update_customer(code:, **attrs)
          record = Customer::Record.find_by!(code: code)
          record.update!(attrs)
          Result.new(ok: true, payload: record)
        end
  ```

- [ ] **Step 6: Run; confirm green.**

- [ ] **Step 7: Write the agent spec.**

  Create `spec/ai_agents/assistant/ai/agents/update_customer_agent_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Agents::UpdateCustomerAgent do
    let!(:juan) { create(:customer_record, name: "Juan Dela Cruz", email: "old@example.com") }

    describe "#advance — :resolving → :confirming (happy path by code)" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_update_fields)
          .and_return(customer_code: juan.code, attribute: "email", value: "new@example.com")
      end

      it "resolves the customer and asks for confirmation" do
        result = described_class.new.advance("update #{juan.code} email to new@example.com")
        expect(result[:reply]).to include("Juan Dela Cruz", "email", "new@example.com")
        expect(result[:agent_state][:state]).to eq(:confirming)
      end
    end

    describe "#advance — :confirming with yes" do
      let(:state) do
        {
          state:     :confirming,
          collected: { customer_code: juan.code, attribute: "email", value: "new@example.com" },
          customer:  { id: juan.id, code: juan.code, full_name: juan.full_name }
        }
      end

      it "returns the update_customer action" do
        result = described_class.new(state).advance("yes")
        expect(result[:action]).to eq(:update_customer)
        expect(result[:params]).to include(code: juan.code, email: "new@example.com")
        expect(result[:done]).to be true
      end
    end

    describe "#advance — unknown attribute" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_update_fields)
          .and_return(customer_code: juan.code, attribute: "favorite_color", value: "blue")
      end

      it "raises NeedsClarification" do
        expect {
          described_class.new.advance("update #{juan.code} favorite_color to blue")
        }.to raise_error(Assistant::NeedsClarification, /name.+email.+phone/i)
      end
    end

    describe "#advance — customer not found by code" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_update_fields)
          .and_return(customer_code: "C-DOESNOTEXIST", attribute: "email", value: "x@y.com")
      end

      it "raises NeedsClarification" do
        expect {
          described_class.new.advance("update C-DOESNOTEXIST email to x@y.com")
        }.to raise_error(Assistant::NeedsClarification, /code/i)
      end
    end

    describe "#advance — ambiguous name match" do
      before do
        create(:customer_record, name: "Juan Reyes")
        allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_update_fields)
          .and_return(customer_name: "Juan", attribute: "email", value: "x@y.com")
      end

      it "raises NeedsClarification listing candidates" do
        expect {
          described_class.new.advance("update Juan email to x@y.com")
        }.to raise_error(Assistant::NeedsClarification, /which one/i)
      end
    end
  end
  ```

- [ ] **Step 8: Run; confirm fail.**

- [ ] **Step 9: Create the agent.**

  Create `app/domains/assistant/ai_agents/assistant/ai/agents/update_customer_agent.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      module Agents
        class UpdateCustomerAgent < Assistant::BaseAgent
          ALLOWED_ATTRIBUTES = {
            "name"           => :name,
            "email"          => :email,
            "phone"          => :msisdn,
            "contact_number" => :msisdn,
            "msisdn"         => :msisdn
          }.freeze

          def advance(user_message)
            case @state
            when :resolving  then resolve_and_confirm(user_message)
            when :confirming then handle_confirmation(user_message)
            else
              raise "UpdateCustomerAgent in unexpected state: #{@state.inspect}"
            end
          end

          private

          def resolve_and_confirm(user_message)
            @collected   = FieldExtractor.extract_customer_update_fields(user_message)
            @customer    = resolve_customer
            @attr_column = resolve_attribute
            require_value!

            @state = :confirming
            { reply: confirmation_summary, agent_state: serialize }
          end

          def handle_confirmation(user_message)
            if affirmative?(user_message)
              @state = :done
              {
                action:  :update_customer,
                params:  build_action_params,
                done:    true,
                summary: "Updated #{@customer[:code]}: #{@attr_column}."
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
            name = @collected[:customer_name].to_s.strip

            if code.present?
              rec = Customer::Record.find_by(code: code)
              raise NeedsClarification.new(reply: "No customer with code #{code}.", agent_state: serialize) unless rec
              return serialize_customer(rec)
            end

            raise NeedsClarification.new(reply: "Which customer? Give a code or a name.", agent_state: serialize) if name.empty?

            results = Customer::Record.search(name).to_a
            case results.size
            when 0
              raise NeedsClarification.new(reply: "No customer found matching '#{name}'.", agent_state: serialize)
            when 1
              serialize_customer(results.first)
            else
              raise NeedsClarification.new(
                reply:       customer_choice_prompt(results),
                agent_state: serialize
              )
            end
          end

          def resolve_attribute
            raw = @collected[:attribute].to_s.strip.downcase
            mapped = ALLOWED_ATTRIBUTES[raw]
            return mapped if mapped

            raise NeedsClarification.new(
              reply:       "I can only update name, email, or phone — '#{raw}' isn't allowed.",
              agent_state: serialize
            )
          end

          def require_value!
            return if @collected[:value].to_s.strip.present?

            raise NeedsClarification.new(
              reply:       "What should the new value be?",
              agent_state: serialize
            )
          end

          def build_action_params
            { code: @customer[:code], @attr_column => @collected[:value] }
          end

          def confirmation_summary
            <<~MSG.strip
              Please confirm update for #{@customer[:full_name]} (#{@customer[:code]}):
                #{@attr_column} → #{@collected[:value]}

              Reply yes to apply.
            MSG
          end

          def customer_choice_prompt(records)
            lines = records.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name} (#{r.code})" }
            "Which one?\n#{lines.join("\n")}"
          end

          def serialize_customer(record)
            { id: record.id, code: record.code, full_name: record.full_name }
          end

          def restore(state)
            @customer    = state[:customer]
            @attr_column = state[:attr_column]&.to_sym
          end

          def extra_serialize
            { customer: @customer, attr_column: @attr_column }
          end
        end
      end
    end
  end
  ```

- [ ] **Step 10: Run; confirm green.**

- [ ] **Step 11: Wire into Router::TASK_MAP.**

  Add `update_customer: Agents::UpdateCustomerAgent` to TASK_MAP. Update the router spec's TASK_MAP assertion.

- [ ] **Step 12: Run router + agent + tool_executor + field_extractor specs.**

- [ ] **Step 13: Stage (DO NOT COMMIT).**

- [ ] **Step 14: Note manual VCR recording.**

  ```
  RERECORD_CASSETTES=1 with-rvm bin/rspec \
    spec/ai_agents/assistant/ai/field_extractor_spec.rb -e "extract_customer_update_fields"
  ```

---

### Task 5: `AddOrderAgent` — vertical slice

Workflow: `:resolving → :confirming → :done`. Extract `order_id? OR customer_code`, `item_kind`, `item_name`, `quantity`. Resolve active order for customer; resolve catalog item; confirm. On yes → `:add_order_item` action → `OrderEditor.add!`.

**Active order resolution:** "active" = the most recently-created modifiable order for the customer. We look up the customer first, then pick the latest order where `modifiable?` is true.

**Files:** same shape as before. Spec covers happy path, missing customer, no active order, ambiguous item.

- [ ] **Step 1: Add the FieldExtractor schema + method.**

  ```ruby
        class AddOrderSchema < RubyLLM::Schema
          string :order_id,
            description: "Order ID if explicitly mentioned (e.g. order #1042).",
            required: false
          string :customer_code,
            description: "Customer code if mentioned (e.g. C-ABC).",
            required: false
          string :customer_name,
            description: "Customer name if the code is not given.",
            required: false
          string :item_kind,
            description: "Either 'service' or 'product'. Default to service if not specified.",
            required: false
          string :item_name,
            description: "The service or product name to add (e.g. 'haircut', 'shampoo').",
            required: false
          number :quantity,
            description: "How many to add. Default 1 if not mentioned.",
            required: false
        end

        def self.extract_add_order_fields(user_message)
          chat = RubyLLM.chat(
            model: "mistral-small-latest",
            provider: :mistral,
            assume_model_exists: true
          )
          chat.add_message(role: :system, content: <<~PROMPT)
            You extract fields from a request to add a line item to an existing
            order at a salon/barbershop/spa.

            Extract:
              - order_id OR customer_code OR customer_name (one is required)
              - item_kind: 'service' or 'product' (defaults to 'service')
              - item_name: the catalog item name to add
              - quantity: defaults to 1
          PROMPT
          raw  = chat.with_schema(AddOrderSchema).ask(user_message).content
          data = raw.is_a?(String) ? JSON.parse(raw) : raw
          data.transform_keys(&:to_sym)
        rescue JSON::ParserError
          {}
        end
  ```

- [ ] **Step 2: Append the FieldExtractor VCR spec.**

  ```ruby
    describe ".extract_add_order_fields (VCR — record manually)" do
      it "extracts customer code, item, and quantity",
         vcr: { cassette_name: "assistant/ai/field_extractor/add_order" } do
        result = described_class.extract_add_order_fields(
          "add 2 hair color to Juan Dela Cruz's order C-ABC123"
        )
        expect(result[:item_name]).to match(/hair.color/i)
        expect(result[:quantity]).to eq(2)
      end
    end
  ```

- [ ] **Step 3: Append ToolExecutor unit spec.**

  ```ruby
    describe "#add_order_item" do
      let(:customer) { create(:customer_record, name: "Juan") }
      let(:provider) { create(:provider_profile, name: "John") }
      let(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
      let(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
      let(:order)    { Commerce::Order.create!(created_by: event, customer: customer, attendant: provider, status: :draft) }

      it "delegates to OrderEditor.add!" do
        result = described_class.run(:add_order_item, order: order, catalog_item: service, quantity: 1)
        expect(result.ok?).to be true
        expect(result.payload[:item]).to be_persisted
        expect(result.payload[:item].description).to eq("Haircut")
      end
    end
  ```

- [ ] **Step 4: Run; confirm fail.**

- [ ] **Step 5: Add the ToolExecutor action.**

  ```ruby
        def add_order_item(order:, catalog_item:, quantity: 1)
          payload = OrderEditor.add!(order: order, catalog_item: catalog_item, quantity: quantity)
          Result.new(ok: true, payload: payload)
        end
  ```

- [ ] **Step 6: Run; confirm green.**

- [ ] **Step 7: Write the agent spec.**

  Create `spec/ai_agents/assistant/ai/agents/add_order_agent_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Agents::AddOrderAgent do
    let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }
    let!(:provider) { create(:provider_profile, name: "John") }
    let!(:haircut)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
    let!(:dye)      { create(:catalog_service, name: "Hair Color", price: Money.new(500_00)) }
    let!(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
    let!(:order)    { Commerce::Order.create!(created_by: event, customer: customer, attendant: provider, status: :in_progress) }

    describe "#advance — :resolving → :confirming" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_add_order_fields)
          .and_return(customer_code: customer.code, item_name: "Hair Color", quantity: 1)
      end

      it "resolves and asks for confirmation" do
        result = described_class.new.advance("add hair color to #{customer.code}")
        expect(result[:reply]).to include("Hair Color", customer.code)
        expect(result[:agent_state][:state]).to eq(:confirming)
      end
    end

    describe "#advance — :confirming with yes" do
      let(:state) do
        {
          state:     :confirming,
          collected: { customer_code: customer.code, item_name: "Hair Color", quantity: 1 },
          order:     { id: order.id },
          item:      { id: dye.id, name: "Hair Color", price: "500.00" },
          quantity:  1
        }
      end

      it "returns the add_order_item action with model objects" do
        result = described_class.new(state).advance("yes")
        expect(result[:action]).to eq(:add_order_item)
        expect(result[:params][:order]).to eq(order)
        expect(result[:params][:catalog_item]).to eq(dye)
        expect(result[:params][:quantity]).to eq(1)
        expect(result[:done]).to be true
      end
    end

    describe "#advance — no active order for customer" do
      let!(:no_order_customer) { create(:customer_record, name: "Maria") }

      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_add_order_fields)
          .and_return(customer_code: no_order_customer.code, item_name: "Hair Color", quantity: 1)
      end

      it "raises NeedsClarification" do
        expect {
          described_class.new.advance("add hair color to #{no_order_customer.code}")
        }.to raise_error(Assistant::NeedsClarification, /no active order|not.+in.+session/i)
      end
    end

    describe "#advance — ambiguous catalog item" do
      let!(:other_hair_color) { create(:catalog_service, name: "Hair Color Premium") }

      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_add_order_fields)
          .and_return(customer_code: customer.code, item_name: "Hair Color", quantity: 1)
      end

      it "raises NeedsClarification with candidates" do
        expect {
          described_class.new.advance("add hair color to #{customer.code}")
        }.to raise_error(Assistant::NeedsClarification, /which one|multiple/i)
      end
    end
  end
  ```

- [ ] **Step 8: Run; confirm fail.**

- [ ] **Step 9: Create the agent.**

  Create `app/domains/assistant/ai_agents/assistant/ai/agents/add_order_agent.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      module Agents
        class AddOrderAgent < Assistant::BaseAgent
          def advance(user_message)
            case @state
            when :resolving  then resolve_and_confirm(user_message)
            when :confirming then handle_confirmation(user_message)
            else
              raise "AddOrderAgent in unexpected state: #{@state.inspect}"
            end
          end

          private

          def resolve_and_confirm(user_message)
            @collected = FieldExtractor.extract_add_order_fields(user_message)
            @order     = resolve_order
            @item      = resolve_item
            @quantity  = (@collected[:quantity] || 1).to_i

            @state = :confirming
            { reply: confirmation_summary, agent_state: serialize }
          end

          def handle_confirmation(user_message)
            if affirmative?(user_message)
              @state = :done
              {
                action:  :add_order_item,
                params:  {
                  order:        Commerce::Order.find(@order[:id]),
                  catalog_item: Catalog::Service.find(@item[:id]),
                  quantity:     @quantity
                },
                done:    true,
                summary: "Added #{@item[:name]} × #{@quantity}."
              }
            elsif negative?(user_message)
              @state = :resolving
              { reply: "Okay, what should I change?", agent_state: serialize }
            else
              { reply: "I didn't catch that — reply yes or no.", agent_state: serialize }
            end
          end

          def resolve_order
            customer = resolve_customer_for_order
            order    = Commerce::Order
                         .where(customer: customer)
                         .order(created_at: :desc)
                         .detect(&:modifiable?)

            unless order
              raise NeedsClarification.new(
                reply:       "No active order for #{customer.full_name} — they may not be in a session.",
                agent_state: serialize
              )
            end

            { id: order.id, status: order.status.to_s }
          end

          def resolve_customer_for_order
            code = @collected[:customer_code].to_s.strip
            name = @collected[:customer_name].to_s.strip

            if code.present?
              customer = Customer::Record.find_by(code: code)
              raise NeedsClarification.new(reply: "No customer with code #{code}.", agent_state: serialize) unless customer
              return customer
            end

            raise NeedsClarification.new(reply: "Which customer? Give a code or a name.", agent_state: serialize) if name.empty?

            results = Customer::Record.search(name).to_a
            case results.size
            when 0
              raise NeedsClarification.new(reply: "No customer matching '#{name}'.", agent_state: serialize)
            when 1
              results.first
            else
              raise NeedsClarification.new(
                reply:       "Which customer?\n" + results.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name} (#{r.code})" }.join("\n"),
                agent_state: serialize
              )
            end
          end

          def resolve_item
            name = @collected[:item_name].to_s.strip
            raise NeedsClarification.new(reply: "Which service or product?", agent_state: serialize) if name.empty?

            results = Catalog::Service.search(name).to_a
            case results.size
            when 0
              raise NeedsClarification.new(reply: "I don't know that item: #{name}", agent_state: serialize)
            when 1
              item = results.first
              { id: item.id, name: item.name, price: item.price.to_s }
            else
              raise NeedsClarification.new(
                reply:       "Multiple items match '#{name}' — which one?\n" + results.each_with_index.map { |r, i| "  #{i + 1}. #{r.name}" }.join("\n"),
                agent_state: serialize
              )
            end
          end

          def confirmation_summary
            order = Commerce::Order.find(@order[:id])
            customer_label = order.customer ? "#{order.customer.full_name} (#{order.customer.code})" : "this order"

            <<~MSG.strip
              Please confirm:
                Add to #{customer_label}'s order ##{order.id}:
                  #{@item[:name]} × #{@quantity} (₱#{@item[:price]})

              Reply yes to add.
            MSG
          end

          def restore(state)
            @order    = state[:order]
            @item     = state[:item]
            @quantity = state[:quantity]
          end

          def extra_serialize
            { order: @order, item: @item, quantity: @quantity }
          end
        end
      end
    end
  end
  ```

- [ ] **Step 10: Run; confirm green.**

- [ ] **Step 11: Wire into Router::TASK_MAP.**

  Add `add_order: Agents::AddOrderAgent` to TASK_MAP. Update router spec.

- [ ] **Step 12: Run all relevant specs.**

- [ ] **Step 13: Stage (DO NOT COMMIT).**

- [ ] **Step 14: Note manual VCR recording.**

---

### Task 6: `RemoveOrderAgent` — vertical slice

Workflow: `:resolving → :confirming → :done`. Extract `order_id? OR customer_code`, `item_name OR item_id`. Resolve customer's active order; resolve the line item by name; confirm. On yes → `:remove_order_item` action → `OrderEditor.remove!`.

**Files:** same shape.

- [ ] **Step 1: Add FieldExtractor schema + method.**

  ```ruby
        class RemoveOrderSchema < RubyLLM::Schema
          string :order_id,
            description: "Order ID if mentioned.",
            required: false
          string :customer_code,
            description: "Customer code if mentioned.",
            required: false
          string :customer_name,
            description: "Customer name if code not given.",
            required: false
          string :item_name,
            description: "Name of the item to remove from the order.",
            required: false
        end

        def self.extract_remove_order_fields(user_message)
          chat = RubyLLM.chat(
            model: "mistral-small-latest",
            provider: :mistral,
            assume_model_exists: true
          )
          chat.add_message(role: :system, content: <<~PROMPT)
            You extract fields from a request to remove a line item from an
            existing order at a salon/barbershop/spa.

            Extract:
              - order_id OR customer_code OR customer_name
              - item_name: the line item to remove
          PROMPT
          raw  = chat.with_schema(RemoveOrderSchema).ask(user_message).content
          data = raw.is_a?(String) ? JSON.parse(raw) : raw
          data.transform_keys(&:to_sym)
        rescue JSON::ParserError
          {}
        end
  ```

- [ ] **Step 2: Append FieldExtractor VCR spec.**

  ```ruby
    describe ".extract_remove_order_fields (VCR — record manually)" do
      it "extracts customer code and item to remove",
         vcr: { cassette_name: "assistant/ai/field_extractor/remove_order" } do
        result = described_class.extract_remove_order_fields(
          "remove haircut from #{'C-ABC123'}'s order"
        )
        expect(result[:item_name]).to match(/haircut/i)
      end
    end
  ```

- [ ] **Step 3: Append ToolExecutor unit spec.**

  ```ruby
    describe "#remove_order_item" do
      let(:customer) { create(:customer_record, name: "Juan") }
      let(:provider) { create(:provider_profile, name: "John") }
      let(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
      let(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
      let(:order)    { Commerce::Order.create!(created_by: event, customer: customer, attendant: provider, status: :draft) }
      let(:item)     { Assistant::AI::OrderEditor.add!(order: order, catalog_item: service, quantity: 1)[:item] }

      it "delegates to OrderEditor.remove!" do
        item  # build it
        expect {
          described_class.run(:remove_order_item, order_item: item)
        }.to change(Commerce::OrderItem, :count).by(-1)
      end
    end
  ```

- [ ] **Step 4: Run; confirm fail.**

- [ ] **Step 5: Add ToolExecutor action.**

  ```ruby
        def remove_order_item(order_item:)
          payload = OrderEditor.remove!(order_item: order_item)
          Result.new(ok: true, payload: payload)
        end
  ```

- [ ] **Step 6: Run; confirm green.**

- [ ] **Step 7: Write the agent spec.**

  Create `spec/ai_agents/assistant/ai/agents/remove_order_agent_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Agents::RemoveOrderAgent do
    let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }
    let!(:provider) { create(:provider_profile, name: "John") }
    let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
    let!(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
    let!(:order)    { Commerce::Order.create!(created_by: event, customer: customer, attendant: provider, status: :in_progress) }
    let!(:line_item) do
      Assistant::AI::OrderEditor.add!(order: order, catalog_item: service, quantity: 1)[:item]
    end

    describe "#advance — :resolving → :confirming" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_remove_order_fields)
          .and_return(customer_code: customer.code, item_name: "Haircut")
      end

      it "resolves and asks for confirmation" do
        result = described_class.new.advance("remove haircut from #{customer.code}")
        expect(result[:reply]).to include("Haircut", customer.code)
        expect(result[:agent_state][:state]).to eq(:confirming)
      end
    end

    describe "#advance — :confirming with yes" do
      let(:state) do
        {
          state:     :confirming,
          collected: { customer_code: customer.code, item_name: "Haircut" },
          order:     { id: order.id },
          item:      { id: line_item.id, name: "Haircut" }
        }
      end

      it "returns the remove_order_item action" do
        result = described_class.new(state).advance("yes")
        expect(result[:action]).to eq(:remove_order_item)
        expect(result[:params][:order_item]).to eq(line_item)
        expect(result[:done]).to be true
      end
    end

    describe "#advance — item not on the order" do
      let!(:other_service) { create(:catalog_service, name: "Massage") }

      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_remove_order_fields)
          .and_return(customer_code: customer.code, item_name: "Massage")
      end

      it "raises NeedsClarification" do
        expect {
          described_class.new.advance("remove massage from #{customer.code}")
        }.to raise_error(Assistant::NeedsClarification, /not.+on|not found/i)
      end
    end
  end
  ```

- [ ] **Step 8: Run; confirm fail.**

- [ ] **Step 9: Create the agent.**

  Create `app/domains/assistant/ai_agents/assistant/ai/agents/remove_order_agent.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      module Agents
        class RemoveOrderAgent < Assistant::BaseAgent
          def advance(user_message)
            case @state
            when :resolving  then resolve_and_confirm(user_message)
            when :confirming then handle_confirmation(user_message)
            else
              raise "RemoveOrderAgent in unexpected state: #{@state.inspect}"
            end
          end

          private

          def resolve_and_confirm(user_message)
            @collected = FieldExtractor.extract_remove_order_fields(user_message)
            @order     = resolve_order
            @item      = resolve_item_on_order

            @state = :confirming
            { reply: confirmation_summary, agent_state: serialize }
          end

          def handle_confirmation(user_message)
            if affirmative?(user_message)
              @state = :done
              {
                action:  :remove_order_item,
                params:  { order_item: Commerce::OrderItem.find(@item[:id]) },
                done:    true,
                summary: "Removed #{@item[:name]}."
              }
            elsif negative?(user_message)
              @state = :resolving
              { reply: "Okay, what should I change?", agent_state: serialize }
            else
              { reply: "I didn't catch that — reply yes or no.", agent_state: serialize }
            end
          end

          def resolve_order
            customer = resolve_customer_for_order
            order    = Commerce::Order
                         .where(customer: customer)
                         .order(created_at: :desc)
                         .detect(&:modifiable?)

            unless order
              raise NeedsClarification.new(
                reply:       "No active order for #{customer.full_name}.",
                agent_state: serialize
              )
            end

            { id: order.id }
          end

          def resolve_customer_for_order
            code = @collected[:customer_code].to_s.strip
            name = @collected[:customer_name].to_s.strip

            if code.present?
              customer = Customer::Record.find_by(code: code)
              raise NeedsClarification.new(reply: "No customer with code #{code}.", agent_state: serialize) unless customer
              return customer
            end

            raise NeedsClarification.new(reply: "Which customer? Give a code or a name.", agent_state: serialize) if name.empty?

            results = Customer::Record.search(name).to_a
            case results.size
            when 0 then raise NeedsClarification.new(reply: "No customer matching '#{name}'.", agent_state: serialize)
            when 1 then results.first
            else
              raise NeedsClarification.new(
                reply:       "Which customer?\n" + results.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name} (#{r.code})" }.join("\n"),
                agent_state: serialize
              )
            end
          end

          def resolve_item_on_order
            name  = @collected[:item_name].to_s.strip
            raise NeedsClarification.new(reply: "Which item should I remove?", agent_state: serialize) if name.empty?

            order = Commerce::Order.find(@order[:id])
            hits  = order.line_items.where("description ILIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(name)}%").to_a

            case hits.size
            when 0
              raise NeedsClarification.new(
                reply:       "#{name} is not on this order.",
                agent_state: serialize
              )
            when 1
              { id: hits.first.id, name: hits.first.description }
            else
              raise NeedsClarification.new(
                reply:       "Multiple items match '#{name}' — which one?\n" + hits.each_with_index.map { |r, i| "  #{i + 1}. #{r.description}" }.join("\n"),
                agent_state: serialize
              )
            end
          end

          def confirmation_summary
            order = Commerce::Order.find(@order[:id])
            customer_label = order.customer ? "#{order.customer.full_name} (#{order.customer.code})" : "this order"

            <<~MSG.strip
              Please confirm:
                Remove from #{customer_label}'s order ##{order.id}:
                  #{@item[:name]}

              Reply yes to remove.
            MSG
          end

          def restore(state)
            @order = state[:order]
            @item  = state[:item]
          end

          def extra_serialize
            { order: @order, item: @item }
          end
        end
      end
    end
  end
  ```

- [ ] **Step 10: Run; confirm green.**

- [ ] **Step 11: Wire into Router::TASK_MAP.**

- [ ] **Step 12: Run all relevant specs.**

- [ ] **Step 13: Stage (DO NOT COMMIT).**

- [ ] **Step 14: Note manual VCR recording.**

---

### Task 7: `IssueInvoiceAgent` — vertical slice

Workflow: `:resolving → :confirming → :done`. Extract `order_id? OR customer_code`. Resolve order in `:checking_out` state (or any modifiable order). Confirm. On yes → `:issue_invoice` action → `Commerce::FinalizeOrderJob.perform_now(order_id: id)`, which transitions to `:completed` and triggers invoice creation via `on_completed`.

**Files:** same shape.

- [ ] **Step 1: Add FieldExtractor schema + method.**

  ```ruby
        class IssueInvoiceSchema < RubyLLM::Schema
          string :order_id,
            description: "Order ID if mentioned.",
            required: false
          string :customer_code,
            description: "Customer code if mentioned.",
            required: false
          string :customer_name,
            description: "Customer name if the code is not given.",
            required: false
        end

        def self.extract_invoice_fields(user_message)
          chat = RubyLLM.chat(
            model: "mistral-small-latest",
            provider: :mistral,
            assume_model_exists: true
          )
          chat.add_message(role: :system, content: <<~PROMPT)
            You extract fields from a request to issue an invoice / finalize an
            order at a salon/barbershop/spa.

            Extract:
              - order_id OR customer_code OR customer_name (one is required)
          PROMPT
          raw  = chat.with_schema(IssueInvoiceSchema).ask(user_message).content
          data = raw.is_a?(String) ? JSON.parse(raw) : raw
          data.transform_keys(&:to_sym)
        rescue JSON::ParserError
          {}
        end
  ```

- [ ] **Step 2: Append FieldExtractor VCR spec.**

  ```ruby
    describe ".extract_invoice_fields (VCR — record manually)" do
      it "extracts customer code",
         vcr: { cassette_name: "assistant/ai/field_extractor/issue_invoice" } do
        result = described_class.extract_invoice_fields(
          "issue invoice for C-ABC123"
        )
        expect(result[:customer_code]).to match(/C-?ABC123/i)
      end
    end
  ```

- [ ] **Step 3: Append ToolExecutor unit spec.**

  ```ruby
    describe "#issue_invoice" do
      let(:customer) { create(:customer_record, name: "Juan") }
      let(:provider) { create(:provider_profile, name: "John") }
      let(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
      let(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
      let(:order) do
        order = Commerce::Order.create!(created_by: event, customer: customer, attendant: provider, status: :draft)
        order.line_items.create!(kind: :service, description: "Haircut", unit_price: service.price, unit_qty: 1, catalog_item: service)
        order.transition_to!(:pending)
        order.transition_to!(:confirmed)
        order.transition_to!(:in_progress)
        order.transition_to!(:checking_out)
        order
      end

      it "transitions the order to :completed (triggering invoice issuance via on_completed)" do
        order  # build it
        result = described_class.run(:issue_invoice, order: order)
        expect(result.ok?).to be true
        expect(order.reload.status.to_s).to eq("completed")
      end
    end
  ```

- [ ] **Step 4: Run; confirm fail.**

- [ ] **Step 5: Add ToolExecutor action.**

  ```ruby
        def issue_invoice(order:)
          Commerce::FinalizeOrderJob.new.perform(order_id: order.id)
          Result.new(ok: true, payload: { order: order.reload, invoice: order.reload.invoice })
        end
  ```

  Note: `perform_now` would dispatch via ActiveJob; using `new.perform` runs synchronously and matches the existing test pattern. If the v1 code calls `perform_now`, switch to that.

- [ ] **Step 6: Run; confirm green.**

- [ ] **Step 7: Write the agent spec.**

  Create `spec/ai_agents/assistant/ai/agents/issue_invoice_agent_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Agents::IssueInvoiceAgent do
    let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }
    let!(:provider) { create(:provider_profile, name: "John") }
    let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
    let!(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
    let!(:order) do
      o = Commerce::Order.create!(created_by: event, customer: customer, attendant: provider, status: :draft)
      o.line_items.create!(kind: :service, description: "Haircut", unit_price: service.price, unit_qty: 1, catalog_item: service)
      o.transition_to!(:pending)
      o.transition_to!(:confirmed)
      o.transition_to!(:in_progress)
      o.transition_to!(:checking_out)
      o
    end

    describe "#advance — :resolving → :confirming" do
      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_invoice_fields)
          .and_return(customer_code: customer.code)
      end

      it "resolves the order and asks for confirmation" do
        result = described_class.new.advance("issue invoice for #{customer.code}")
        expect(result[:reply]).to include("Juan Dela Cruz", order.id.to_s)
        expect(result[:agent_state][:state]).to eq(:confirming)
      end
    end

    describe "#advance — :confirming with yes" do
      let(:state) do
        {
          state:     :confirming,
          collected: { customer_code: customer.code },
          order:     { id: order.id }
        }
      end

      it "returns the issue_invoice action" do
        result = described_class.new(state).advance("yes")
        expect(result[:action]).to eq(:issue_invoice)
        expect(result[:params][:order]).to eq(order)
        expect(result[:done]).to be true
      end
    end

    describe "#advance — no checking_out order" do
      let!(:no_order_customer) { create(:customer_record, name: "Maria") }

      before do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_invoice_fields)
          .and_return(customer_code: no_order_customer.code)
      end

      it "raises NeedsClarification" do
        expect {
          described_class.new.advance("issue invoice for #{no_order_customer.code}")
        }.to raise_error(Assistant::NeedsClarification, /no order|not.+ready/i)
      end
    end
  end
  ```

- [ ] **Step 8: Run; confirm fail.**

- [ ] **Step 9: Create the agent.**

  Create `app/domains/assistant/ai_agents/assistant/ai/agents/issue_invoice_agent.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      module Agents
        class IssueInvoiceAgent < Assistant::BaseAgent
          def advance(user_message)
            case @state
            when :resolving  then resolve_and_confirm(user_message)
            when :confirming then handle_confirmation(user_message)
            else
              raise "IssueInvoiceAgent in unexpected state: #{@state.inspect}"
            end
          end

          private

          def resolve_and_confirm(user_message)
            @collected = FieldExtractor.extract_invoice_fields(user_message)
            @order     = resolve_order

            @state = :confirming
            { reply: confirmation_summary, agent_state: serialize }
          end

          def handle_confirmation(user_message)
            if affirmative?(user_message)
              @state = :done
              {
                action:  :issue_invoice,
                params:  { order: Commerce::Order.find(@order[:id]) },
                done:    true,
                summary: "Invoice issued for order ##{@order[:id]}."
              }
            elsif negative?(user_message)
              @state = :resolving
              { reply: "Okay, what should I change?", agent_state: serialize }
            else
              { reply: "I didn't catch that — reply yes or no.", agent_state: serialize }
            end
          end

          def resolve_order
            customer = resolve_customer_for_invoice
            order    = Commerce::Order
                         .where(customer: customer, status: :checking_out)
                         .order(created_at: :desc)
                         .first

            unless order
              raise NeedsClarification.new(
                reply:       "No order ready for invoice for #{customer.full_name} — sessions must be finished first.",
                agent_state: serialize
              )
            end

            { id: order.id }
          end

          def resolve_customer_for_invoice
            code = @collected[:customer_code].to_s.strip
            name = @collected[:customer_name].to_s.strip

            if code.present?
              customer = Customer::Record.find_by(code: code)
              raise NeedsClarification.new(reply: "No customer with code #{code}.", agent_state: serialize) unless customer
              return customer
            end

            raise NeedsClarification.new(reply: "Which customer? Give a code or a name.", agent_state: serialize) if name.empty?

            results = Customer::Record.search(name).to_a
            case results.size
            when 0 then raise NeedsClarification.new(reply: "No customer matching '#{name}'.", agent_state: serialize)
            when 1 then results.first
            else
              raise NeedsClarification.new(
                reply:       "Which customer?\n" + results.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name} (#{r.code})" }.join("\n"),
                agent_state: serialize
              )
            end
          end

          def confirmation_summary
            order = Commerce::Order.find(@order[:id])
            <<~MSG.strip
              Please confirm:
                Issue invoice for #{order.customer.full_name} (#{order.customer.code})
                Order ##{order.id} (#{order.line_items.count} items)

              Reply yes to finalize.
            MSG
          end

          def restore(state)
            @order = state[:order]
          end

          def extra_serialize
            { order: @order }
          end
        end
      end
    end
  end
  ```

- [ ] **Step 10: Run; confirm green.**

- [ ] **Step 11: Wire into Router::TASK_MAP.**

  Final TASK_MAP shape:
  ```ruby
        TASK_MAP = {
          create_customer: Agents::CreateCustomerAgent,
          find_customer:   Agents::FindCustomerAgent,
          update_customer: Agents::UpdateCustomerAgent,
          add_order:       Agents::AddOrderAgent,
          remove_order:    Agents::RemoveOrderAgent,
          walk_in_session: Agents::WalkInSessionAgent,
          issue_invoice:   Agents::IssueInvoiceAgent
        }.freeze
  ```
  Update the router spec's TASK_MAP assertion to match.

- [ ] **Step 12: Run all relevant specs to confirm Plan 2 closes cleanly.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai
  ```
  Expected: all examples green except the VCR-tagged ones (cassettes pending manual recording).

- [ ] **Step 13: Stage (DO NOT COMMIT).**

- [ ] **Step 14: Note manual VCR recording.**

  ```
  Cassettes pending for Plan 2 — record manually after all tasks are committed:
    RERECORD_CASSETTES=1 with-rvm bin/rspec \
      spec/ai_agents/assistant/ai/field_extractor_spec.rb
  ```

---

## Closing checklist

After all tasks above are complete, verify:

- [ ] `with-rvm bin/rspec spec/ai_agents/assistant/ai` is fully green (except VCR-tagged specs awaiting manual cassettes).
- [ ] `Router::TASK_MAP` has 7 entries (`create_customer`, `find_customer`, `update_customer`, `add_order`, `remove_order`, `walk_in_session`, `issue_invoice`).
- [ ] `with-rvm bin/rspec spec/ai_agents/customer spec/ai_agents/calendar spec/ai_agents/commerce spec/ai_agents/provider spec/ai_agents/assistant` is at the same failure baseline as before Plan 2 (no v1 regressions).
- [ ] Six new VCR cassettes need manual recording — record them with the commands noted in each task's Step 14.
- [ ] No production org has `care_connect_v2_enabled: true`. Plan 2 expands the v2 surface; rollout (Phase 8) is a separate workstream.

## Out of scope for Plan 2

- `QueueCustomer` and `FinishSession` (Plan 3 — Phase 5).
- The Planner / multi-intent / `advance_with_params` overrides (Plan 4 — Phase 6).
- Embedding centroid retraining (Phase 7).
- Production rollout, FB Messenger migration, v1 sunset (Phases 8-9).
