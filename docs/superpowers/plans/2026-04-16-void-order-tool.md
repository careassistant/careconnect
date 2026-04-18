# VoidOrder Tool Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a `VoidOrder` tool to `Commerce::ChatAgent` that cancels an order from any non-terminal status, with a required reason and automatic `cancelled_by` assignment from the chat account.

**Architecture:** A single tool class following the existing `Commerce::ChatAgent::Tools::Base` pattern — find order by receipt number, guard on terminal status, call `order.update!` with cancellation fields, broadcast, halt. Prompt updated with a new procedure section. TDD with RSpec.

**Tech Stack:** Ruby on Rails, RSpec, FactoryBot, RubyLLM tools DSL

---

## File Map

| Action | File | Responsibility |
|--------|------|----------------|
| Create | `app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_order.rb` | Tool implementation |
| Create | `spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb` | Test coverage |
| Modify | `app/domains/commerce/ai_agents/commerce/chat_agent.rb` | CAPABILITIES + prompt |

---

### Task 1: Write the VoidOrder spec

**Files:**
- Create: `spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb`

- [ ] **Step 1: Create the spec file with all test cases**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::ChatAgent::Tools::VoidOrder, type: :model do
  let!(:account) { create(:account) }
  let!(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let!(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  describe "#execute" do
    context "when the order is in a non-terminal status" do
      let!(:order) do
        create(:commerce_order, :checking_out, :with_service_item).tap do |o|
          o.update_column(:receipt_number, "ORD-2026-0001")
        end
      end

      it "cancels a checking_out order" do
        expect do
          tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Customer changed their mind"
          )
        end.to change { order.reload.status }.from("checking_out").to("cancelled")
      end

      it "returns a success message mentioning the receipt number" do
        result = tool.execute(
          order_receipt_number: order.receipt_number,
          cancellation_reason: "Customer changed their mind"
        )
        expect(result.content).to include("Success")
        expect(result.content).to include(order.receipt_number)
      end

      it "persists the cancellation_reason" do
        tool.execute(
          order_receipt_number: order.receipt_number,
          cancellation_reason: "Duplicate order"
        )
        expect(order.reload.cancellation_reason).to eq("Duplicate order")
      end

      it "sets cancelled_by to the chat account" do
        tool.execute(
          order_receipt_number: order.receipt_number,
          cancellation_reason: "No longer needed"
        )
        expect(order.reload.cancelled_by).to eq(account)
      end

      it "stamps cancelled_at" do
        expect do
          tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Changed mind"
          )
        end.to change { order.reload.cancelled_at }.from(nil)
      end
    end

    context "when cancelling a draft order" do
      let!(:order) do
        create(:commerce_order).tap do |o|
          o.update_column(:receipt_number, "ORD-2026-0010")
        end
      end

      it "cancels successfully" do
        expect do
          tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Created by mistake"
          )
        end.to change { order.reload.status }.from("draft").to("cancelled")
      end
    end

    context "when the order is in a terminal status" do
      context "when the order is completed" do
        let!(:order) do
          create(:commerce_order, :completed).tap do |o|
            o.update_column(:receipt_number, "ORD-2026-0020")
          end
        end

        it "returns a failure message" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Too late"
          )
          expect(result.content).to include("Failure")
          expect(result.content).to include("completed")
        end

        it "does not change the order status" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              cancellation_reason: "Too late"
            )
          end.not_to change { order.reload.status }
        end
      end

      context "when the order is already cancelled" do
        let!(:order) do
          create(:commerce_order, :cancelled).tap do |o|
            o.update_columns(receipt_number: "ORD-2026-0021", cancellation_reason: "Original reason")
          end
        end

        it "returns a failure message" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Cancel again"
          )
          expect(result.content).to include("Failure")
          expect(result.content).to include("cancelled")
        end
      end

      context "when the order is refunded" do
        let!(:order) do
          create(:commerce_order).tap do |o|
            o.update_columns(receipt_number: "ORD-2026-0022", status: "refunded")
          end
        end

        it "returns a failure message" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Refund reversal"
          )
          expect(result.content).to include("Failure")
          expect(result.content).to include("refunded")
        end
      end
    end

    context "when the order does not exist" do
      it "returns a failure message" do
        result = tool.execute(
          order_receipt_number: "ORD-0000-9999",
          cancellation_reason: "Does not matter"
        )
        expect(result.content).to include("Failure")
      end

      it "does not raise" do
        expect do
          tool.execute(
            order_receipt_number: "ORD-0000-9999",
            cancellation_reason: "Does not matter"
          )
        end.not_to raise_error
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec to confirm it fails (class not found)**

Run: `bundle exec rspec spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb --format documentation 2>&1 | tail -5`

Expected: Failure — `uninitialized constant Commerce::ChatAgent::Tools::VoidOrder`

---

### Task 2: Implement the VoidOrder tool

**Files:**
- Create: `app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_order.rb`

- [ ] **Step 1: Create the tool file**

```ruby
# frozen_string_literal: true

module Commerce
  module ChatAgent::Tools # rubocop:disable Style/ClassAndModuleChildren
    class VoidOrder < Base
      description "Cancel/void a #{Order.model_name.human}. " \
                  "Works on any order that is not already completed, cancelled, or refunded."

      param :order_receipt_number,
        desc: "Receipt number of the order to cancel (e.g. ORD-2026-0001)",
        required: true
      param :cancellation_reason,
        desc: "Reason for cancelling the order",
        required: true

      def execute(order_receipt_number:, cancellation_reason:)
        order = Order.find_by!(receipt_number: order_receipt_number)

        if order.status.in?(Order::TERMINAL_STATUSES)
          return halt(
            {
              status: :unfullfilled,
              message: "Failure: Order #{order_receipt_number} is #{order.status} and cannot be cancelled"
            }.to_json
          )
        end

        order.update!(
          status: :cancelled,
          cancellation_reason: cancellation_reason,
          cancelled_by: chat.account
        )

        broadcast_orders(order.id)

        halt(
          {
            status: :unfullfilled,
            message: "Success: Order #{order_receipt_number} has been cancelled",
            data: {type: "order", toon: order.to_string_toon_chat}
          }.to_json
        )
      rescue ActiveRecord::RecordNotFound => e
        halt({status: :unfullfilled, message: "Failure: #{e.message}"}.to_json)
      rescue => e
        halt({status: :unfullfilled, message: "Error: #{e.message}"}.to_json)
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify all tests pass**

Run: `bundle exec rspec spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb --format documentation`

Expected: All examples pass, 0 failures.

- [ ] **Step 3: Run rubocop on the new file**

Run: `bundle exec rubocop app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_order.rb --format simple`

Expected: No offenses detected. If there are autocorrectable offenses, run with `--autocorrect`.

- [ ] **Step 4: Commit the tool and spec**

```bash
git add app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_order.rb spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb
git commit -m "feat(commerce): add VoidOrder tool to ChatAgent

Adds a new tool that cancels an order from any non-terminal status.
Requires order_receipt_number and cancellation_reason. Automatically
sets cancelled_by from the chat account context."
```

---

### Task 3: Update the ChatAgent prompt

**Files:**
- Modify: `app/domains/commerce/ai_agents/commerce/chat_agent.rb`

- [ ] **Step 1: Add to CAPABILITIES array**

In the `CAPABILITIES` constant, add after the "remove a service or product" entry:

```ruby
"cancel/void an order that has not yet been completed, cancelled, or refunded",
```

- [ ] **Step 2: Add to responsibilities bullet list**

In the `instructions` heredoc, update the responsibilities section. Add a new bullet:

```
- Cancelling/voiding an order (any order that is not completed, cancelled, or refunded) — requires a reason
```

- [ ] **Step 3: Add the "Voiding an order" procedure section**

Insert after the "Removing line items procedure" section and before the "Finalizing checkout procedure" section:

```
      Voiding an order procedure:
      - TRIGGER: the user explicitly requests to cancel, void, or abort an order
      - Required: order receipt number and a cancellation reason (why the order is being cancelled)
      - Works on any order that is not already completed, cancelled, or refunded
      - If the user provides a receipt number but no reason, ask for the reason before calling the tool
      - Do NOT ask for confirmation — cancel immediately once you have the receipt number and reason
      - Call void_order exactly once, then stop.
        - The tool returns a string. That string is your response. Copy it into your message, set status "done", and stop.
        - Example success: tool returns "Success: Order ORD-2026-0001 has been cancelled ..." → your message is exactly that string. You are done. Do NOT call any other tool.
        - Example failure: tool returns "Failure: Order ORD-2026-0001 is completed and cannot be cancelled" → your message is exactly that string. You are done. Do not call void_order again.
```

- [ ] **Step 4: Run rubocop on the modified file**

Run: `bundle exec rubocop app/domains/commerce/ai_agents/commerce/chat_agent.rb --format simple`

Expected: No offenses detected. If line length offenses on the new CAPABILITIES entry, split with `\` continuation.

- [ ] **Step 5: Commit the prompt update**

```bash
git add app/domains/commerce/ai_agents/commerce/chat_agent.rb
git commit -m "feat(commerce): update ChatAgent prompt with VoidOrder capability

Adds cancel/void order to CAPABILITIES, responsibilities, and a new
'Voiding an order' procedure section in the agent instructions."
```
