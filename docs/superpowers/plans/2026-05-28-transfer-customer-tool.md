# transfer_customer Tool Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a `transfer_customer` auto tool that moves a queued customer to a different provider by updating the `owner` on their existing `Calendar::Event`.

**Architecture:** Direct owner update on the existing upcoming event — preserves `starts_at` (wait-time ordering) and `session_code`. The tool follows the same `Base < RubyLLM::Tool` pattern as all other assistant tools, is registered in `ToolRegistry`, and both the DispatchAgent and ActorAgent prompts are updated to describe it.

**Tech Stack:** Ruby on Rails, RubyLLM::Tool, RSpec, FactoryBot

---

## Files

| Action | Path | Purpose |
|--------|------|---------|
| Create | `app/domains/assistant/services/tools/transfer_customer.rb` | The tool class |
| Create | `spec/domains/assistant/tools/transfer_customer_spec.rb` | Tool specs |
| Modify | `app/domains/assistant/services/tool_registry.rb` | Register the tool in CATEGORY_TOOLS + TOOL_CLASSES |
| Modify | `app/domains/assistant/services/dispatch_agent.rb` | Add tool to prompt lists + new section + EXAMPLE 11 |
| Modify | `app/domains/assistant/services/actor_agent.rb` | Add "Customer transfer" procedure |

---

## Task 1: Write the failing spec

**Files:**
- Create: `spec/domains/assistant/tools/transfer_customer_spec.rb`

- [ ] **Step 1: Create the spec file**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::TransferCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class < RubyLLM::Tool).to be true }
    it { expect(described_class.trusted?).to be true }
  end

  describe "#execute" do
    let!(:carl)  { create(:customer_record, name: "Carl Transfer") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:bob)   { create(:provider_profile, name: "Bob Reyes") }

    before do
      Assistant::Tools::QueueCustomer.new.execute(
        customer_code: carl.code,
        provider_code: alice.code
      )
    end

    context "when transferring to a different provider" do
      it "updates the event owner to the new provider" do
        described_class.new.execute(customer_code: carl.code, provider_code: bob.code)
        event = Calendar::Event.status_upcoming.where(customer: carl).first
        expect(event.owner).to eq(bob)
      end

      it "returns a success payload with from/to provider codes" do
        result = described_class.new.execute(customer_code: carl.code, provider_code: bob.code)
        expect(result[:session_code]).to be_present
        expect(result[:customer_code]).to eq(carl.code)
        expect(result[:customer_name]).to eq(carl.full_name)
        expect(result[:from_provider_code]).to eq(alice.code)
        expect(result[:to_provider_code]).to eq(bob.code)
        expect(result[:summary]).to match(/Bob Reyes/)
      end
    end

    context "when transferring to the generic queue" do
      it "sets the event owner to Organization.current" do
        described_class.new.execute(customer_code: carl.code, provider_code: "generic")
        event = Calendar::Event.status_upcoming.where(customer: carl).first
        expect(event.owner).to eq(Organization.current)
      end

      it "returns nil for to_provider_code" do
        result = described_class.new.execute(customer_code: carl.code, provider_code: "generic")
        expect(result[:to_provider_code]).to be_nil
        expect(result[:from_provider_code]).to eq(alice.code)
      end
    end

    it "returns not_found for an unknown customer_code" do
      result = described_class.new.execute(customer_code: "CZZZZZ", provider_code: bob.code)
      expect(result).to include(error: "not_found")
    end

    it "returns not_queued when the customer has no upcoming event" do
      Calendar::Event.status_upcoming.where(customer: carl).update_all(status: :cancelled)
      result = described_class.new.execute(customer_code: carl.code, provider_code: bob.code)
      expect(result).to include(error: "not_queued")
    end

    it "returns provider_not_found for an unknown provider_code" do
      result = described_class.new.execute(customer_code: carl.code, provider_code: "PZZZZZ")
      expect(result).to include(error: "provider_not_found")
    end

    it "returns already_assigned when the customer is already under that provider" do
      result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
      expect(result).to include(error: "already_assigned")
    end

    it "returns already_assigned when transferring to generic and already in generic queue" do
      # First move carl to generic
      described_class.new.execute(customer_code: carl.code, provider_code: "generic")
      # Then try again
      result = described_class.new.execute(customer_code: carl.code, provider_code: "generic")
      expect(result).to include(error: "already_assigned")
    end
  end
end
```

- [ ] **Step 2: Run the spec to confirm it fails with NameError**

```bash
with-rvm bin/rspec spec/domains/assistant/tools/transfer_customer_spec.rb --format documentation 2>&1 | tail -10
```

Expected: failure with `uninitialized constant Assistant::Tools::TransferCustomer`

---

## Task 2: Implement the tool

**Files:**
- Create: `app/domains/assistant/services/tools/transfer_customer.rb`

- [ ] **Step 1: Create the tool file**

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class TransferCustomer < Base
      description "Move a queued customer to a different provider (or to the generic line). " \
                  "Pass provider_code=\"generic\" to move to the any-provider queue."
      param :customer_code,
        type: :string,
        required: true,
        desc: "Customer code (e.g. C-ABC1)"
      param :provider_code,
        type: :string,
        required: true,
        desc: "New provider code (e.g. P-XYZ), or \"generic\" to move to the any-provider line"

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = true

      def execute(customer_code:, provider_code:)
        customer = Customer::Record.find_by(code: customer_code)
        return {error: "not_found"} unless customer

        event = upcoming_event_for(customer)
        return {error: "not_queued"} unless event

        new_owner = resolve_owner(provider_code)
        return {error: "provider_not_found"} if provider_code != "generic" && new_owner.nil?

        return {error: "already_assigned"} if event.owner == new_owner

        old_owner = event.owner
        event.update!(owner: new_owner)

        broadcast_sessions event
        broadcast_customers customer
        broadcast_providers old_owner if old_owner.is_a?(Provider::Profile)
        broadcast_providers new_owner if new_owner.is_a?(Provider::Profile)

        {
          session_code: event.hashid,
          customer_code: customer.code,
          customer_name: customer.full_name,
          from_provider_code: old_owner.is_a?(Provider::Profile) ? old_owner.code : nil,
          to_provider_code: new_owner.is_a?(Provider::Profile) ? new_owner.code : nil,
          summary: "#{customer.full_name} transferred to #{provider_label(new_owner)}"
        }.compact
      end

      private

      def upcoming_event_for(customer)
        Calendar::Event.status_upcoming.where(customer: customer).order(:starts_at).first
      end

      def resolve_owner(provider_code)
        return Organization.current if provider_code == "generic"

        Provider::Profile.find_by(code: provider_code)
      end

      def provider_label(owner)
        return "generic queue" unless owner.is_a?(Provider::Profile)

        "#{owner.name} (#{owner.code})"
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec and confirm all examples pass**

```bash
with-rvm bin/rspec spec/domains/assistant/tools/transfer_customer_spec.rb --format documentation 2>&1 | tail -20
```

Expected: all examples pass, 0 failures.

- [ ] **Step 3: Run rubocop on the new file and fix any offenses**

```bash
with-rvm bin/rubocop app/domains/assistant/services/tools/transfer_customer.rb --format simple 2>&1
```

Expected: no offenses detected.

- [ ] **Step 4: Stage the new files**

```bash
git add app/domains/assistant/services/tools/transfer_customer.rb \
        spec/domains/assistant/tools/transfer_customer_spec.rb
```

---

## Task 3: Register in ToolRegistry

**Files:**
- Modify: `app/domains/assistant/services/tool_registry.rb`

- [ ] **Step 1: Add to CATEGORY_TOOLS**

In `tool_registry.rb`, update the three category arrays. Each change is a single line addition:

In `customer_ops`:
```ruby
customer_ops: %i[find_customer create_customer update_customer cancel_queued_customer transfer_customer],
```

In `session_ops` (add after `cancel_queued_customer`):
```ruby
        cancel_queued_customer
        transfer_customer
        start_queued_session
```

In `multi` (add after `cancel_queued_customer`):
```ruby
        cancel_queued_customer
        transfer_customer
        start_queued_session
```

- [ ] **Step 2: Add to TOOL_CLASSES**

Add after the `cancel_queued_customer` entry:
```ruby
      cancel_queued_customer: Tools::CancelQueuedCustomer,
      transfer_customer: Tools::TransferCustomer,
      start_queued_session: Tools::StartQueuedSession,
```

- [ ] **Step 3: Verify the registry loads correctly**

```bash
with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb --format documentation 2>&1 | tail -15
```

Expected: all existing examples pass.

- [ ] **Step 4: Run rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/tool_registry.rb --format simple 2>&1
```

Expected: no offenses detected.

- [ ] **Step 5: Stage the file**

```bash
git add app/domains/assistant/services/tool_registry.rb
```

---

## Task 4: Update the DispatchAgent prompt

**Files:**
- Modify: `app/domains/assistant/services/dispatch_agent.rb`

Four targeted edits — apply them in order.

- [ ] **Step 1: Add `transfer_customer` to the opening WRITE tools list**

Find (around line 39):
```
        (create_customer, update_customer, queue_customer, start_queued_session,
        finish_session, cancel_queued_customer, add_item_to_order) can only be executed
        by ActorAgent — you cannot call them yourself.
```

Replace with:
```
        (create_customer, update_customer, queue_customer, start_queued_session,
        finish_session, cancel_queued_customer, transfer_customer, add_item_to_order) can only be executed
        by ActorAgent — you cannot call them yourself.
```

- [ ] **Step 2: Add `transfer_customer` to the auto tools line**

Find (around line 53):
```
        Auto tools (status "auto", no confirmation): create_customer, queue_customer,
          start_queued_session, add_item_to_order.
```

Replace with:
```
        Auto tools (status "auto", no confirmation): create_customer, queue_customer,
          start_queued_session, add_item_to_order, transfer_customer.
```

- [ ] **Step 3: Add the "Transfer queue entry" section**

Find the exact string:
```
        ## Session start rules (verify all before building the prompt)
```

Insert before it (keeping the existing section intact):
```
        ## Transfer queue entry (verb "transfer", "move", "reassign", "switch provider")

        When staff says "move Carl to Alice", "transfer Carl to Bob", or "switch Carl's provider",
        use transfer_customer. This is an auto tool — emit status "auto" immediately.

        Steps:
        1. Call find_customer to resolve the customer code.
        2. Call find_provider to resolve the new provider code.
        3. Emit status "auto" with a brief announcement and tool_names: ["transfer_customer"].

        Use provider_code "generic" in the prompt when staff says "move to any provider"
        or "remove from [provider]'s queue".

        Do NOT use status "confirmation" for transfer requests. Do NOT ask "Confirm? (yes/no)".

        ## Session start rules (verify all before building the prompt)
```

- [ ] **Step 4: Add EXAMPLE 11**

Find the exact string:
```
        EXAMPLE 10 — cancel queued customer (write tool, two-turn):
```

Add EXAMPLE 11 immediately after the closing `}` of EXAMPLE 10's Turn 2 block, before `      PROMPT`:
```
        EXAMPLE 11 — transfer customer to a different provider (auto tool):
        Input: "move Carl to Alice"
        Resolved: Carl → C-AAA1, Alice → P9N1Q.
        Output:
        {
          "status": "auto",
          "confirmation_message": "Transferring Carl (C-AAA1) to Alice (P9N1Q)...",
          "tool_names": ["transfer_customer"],
          "prompt": "Transfer customer C-AAA1 to provider P9N1Q. Call transfer_customer(customer_code=\\"C-AAA1\\", provider_code=\\"P9N1Q\\"). No confirmation needed — auto tool."
        }
```

- [ ] **Step 5: Run rubocop (prompt changes only touch heredoc strings — expect no offenses)**

```bash
with-rvm bin/rubocop app/domains/assistant/services/dispatch_agent.rb --format simple 2>&1
```

Expected: no offenses detected.

- [ ] **Step 6: Stage the file**

```bash
git add app/domains/assistant/services/dispatch_agent.rb
```

---

## Task 5: Update the ActorAgent prompt

**Files:**
- Modify: `app/domains/assistant/services/actor_agent.rb`

- [ ] **Step 1: Add the "Customer transfer" procedure**

Find the exact string:
```
        ### Read / report requests
```

Insert before it:
```
        ### Customer transfer (transfer_customer)

        Call transfer_customer(customer_code, provider_code).
          Success: tool returns `{session_code, customer_code, from_provider_code, to_provider_code, summary}`.
                   Narrate the transfer: who moved, from which provider, to which provider (use codes). Stop.
          Failure `already_assigned`: narrate that the customer is already assigned to that provider. Stop.
          Failure `not_queued`: narrate that the customer is not currently in the queue. Stop.

        ### Read / report requests
```

- [ ] **Step 2: Run rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/actor_agent.rb --format simple 2>&1
```

Expected: no offenses detected.

- [ ] **Step 3: Stage the file**

```bash
git add app/domains/assistant/services/actor_agent.rb
```

---

## Task 6: Final verification

- [ ] **Step 1: Run all assistant tool specs**

```bash
with-rvm bin/rspec spec/domains/assistant/tools/ --format progress 2>&1 | tail -5
```

Expected: all examples pass, 0 failures.

- [ ] **Step 2: Run tool_registry spec**

```bash
with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb --format progress 2>&1 | tail -5
```

Expected: all examples pass, 0 failures.

- [ ] **Step 3: Run rubocop across all changed files**

```bash
with-rvm bin/rubocop \
  app/domains/assistant/services/tools/transfer_customer.rb \
  app/domains/assistant/services/tool_registry.rb \
  app/domains/assistant/services/dispatch_agent.rb \
  app/domains/assistant/services/actor_agent.rb \
  --format simple 2>&1
```

Expected: no offenses detected.
