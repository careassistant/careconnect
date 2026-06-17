# Cashier Tool Guard Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Guard the four commerce-impacting write tools so they return `{error: :no_cashier}` when no cashier session is open, and surface this requirement in the agent prompts and tool catalog.

**Architecture:** A `cashier_required?` class-level flag (default `false`) is added to `Assistant::Tools::Base`, which overrides `call` to short-circuit before `super` when the flag is `true` and `Current.cashier` is nil. The four affected tools opt in with `def self.cashier_required? = true`. `ToolRegistry#tools` exposes the flag as a fourth column fed into the `DispatchAgent` system prompt. Both agent prompts are updated to handle the `no_cashier` case.

**Tech Stack:** Rails, RubyLLM::Tool, CurrentAttributes, RSpec + FactoryBot

---

### Task 1: Add `cashier_required?` guard to `Assistant::Tools::Base`

**Files:**
- Create: `spec/domains/assistant/tools/base_spec.rb`
- Modify: `app/domains/assistant/services/tools/base.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/base_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::Base do
  describe ".cashier_required?" do
    it "defaults to false" do
      expect(described_class.cashier_required?).to be false
    end
  end

  describe "#call" do
    let(:guarded_tool_class) do
      Class.new(described_class) do
        def self.cashier_required? = true
        def execute = {ok: true}
      end
    end

    let(:free_tool_class) do
      Class.new(described_class) do
        def execute = {ok: true}
      end
    end

    context "when Current.cashier is nil" do
      before { Current.cashier = nil }
      after  { Current.reset }

      it "returns no_cashier for a cashier_required tool" do
        expect(guarded_tool_class.new.call({})).to eq({error: :no_cashier})
      end

      it "passes through for a tool that does not require a cashier" do
        expect(free_tool_class.new.call({})).to eq({ok: true})
      end
    end

    context "when Current.cashier is present" do
      let(:account)  { create(:account) }
      let(:cashier)  { create(:commerce_cashier, account: account) }

      before do
        Current.account = account
        Current.cashier = cashier
      end

      after { Current.reset }

      it "passes through for a cashier_required tool" do
        expect(guarded_tool_class.new.call({})).to eq({ok: true})
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec to confirm it fails**

```bash
rtk proxy with-rvm bin/rspec spec/domains/assistant/tools/base_spec.rb
```

Expected: failures on `cashier_required?` (undefined method) and `#call` guard examples.

- [ ] **Step 3: Implement in `Base`**

Edit `app/domains/assistant/services/tools/base.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class Base < RubyLLM::Tool
      def self.cashier_required? = false

      def call(args)
        return {error: :no_cashier} if self.class.cashier_required? && Current.cashier.nil?

        super
      end

      def broadcast_customers(customer)
        return if customer.in?(Broadcaster.customers)

        Broadcaster.customers << customer
      end

      def broadcast_providers(provider)
        return if provider.in?(Broadcaster.providers)

        Broadcaster.providers << provider
      end

      def broadcast_sessions(event)
        return if event.in?(Broadcaster.sessions)

        Broadcaster.sessions << event
      end

      def broadcast_orders(order)
        return if order.in?(Broadcaster.orders)

        Broadcaster.orders << order
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to confirm it passes**

```bash
rtk proxy with-rvm bin/rspec spec/domains/assistant/tools/base_spec.rb
```

Expected: all examples pass.

- [ ] **Step 5: Stage changes**

```bash
rtk git add app/domains/assistant/services/tools/base.rb spec/domains/assistant/tools/base_spec.rb
```

---

### Task 2: Opt in the 4 cashier-required tools

**Files:**
- Modify: `app/domains/assistant/services/tools/start_queued_session.rb`
- Modify: `app/domains/assistant/services/tools/finish_session.rb`
- Modify: `app/domains/assistant/services/tools/cancel_queued_customer.rb`
- Modify: `app/domains/assistant/services/tools/add_item_to_order.rb`
- Modify: `spec/domains/assistant/tools/start_queued_session_spec.rb`
- Modify: `spec/domains/assistant/tools/finish_session_spec.rb`
- Modify: `spec/domains/assistant/tools/cancel_queued_customer_spec.rb`
- Modify: `spec/domains/assistant/tools/add_item_to_order_spec.rb`

- [ ] **Step 1: Add cashier guard specs to all 4 tool specs**

In each spec file, add a `"cashier guard"` describe block inside the top-level describe. For each file:

**`spec/domains/assistant/tools/finish_session_spec.rb`** — add inside `RSpec.describe Assistant::Tools::FinishSession`:

```ruby
describe "cashier guard" do
  it { expect(described_class.cashier_required?).to be true }

  it "returns no_cashier when Current.cashier is nil" do
    Current.cashier = nil
    result = described_class.new.call({session_code: "QXXX"})
    expect(result).to eq({error: :no_cashier})
  ensure
    Current.reset
  end
end
```

**`spec/domains/assistant/tools/start_queued_session_spec.rb`** — add inside its top-level describe:

```ruby
describe "cashier guard" do
  it { expect(described_class.cashier_required?).to be true }

  it "returns no_cashier when Current.cashier is nil" do
    Current.cashier = nil
    result = described_class.new.call({session_code: "QXXX", provider_code: "P1", service_codes: []})
    expect(result).to eq({error: :no_cashier})
  ensure
    Current.reset
  end
end
```

**`spec/domains/assistant/tools/cancel_queued_customer_spec.rb`** — add inside its top-level describe:

```ruby
describe "cashier guard" do
  it { expect(described_class.cashier_required?).to be true }

  it "returns no_cashier when Current.cashier is nil" do
    Current.cashier = nil
    result = described_class.new.call({customer_code: "C-XXX"})
    expect(result).to eq({error: :no_cashier})
  ensure
    Current.reset
  end
end
```

**`spec/domains/assistant/tools/add_item_to_order_spec.rb`** — add inside its top-level describe:

```ruby
describe "cashier guard" do
  it { expect(described_class.cashier_required?).to be true }

  it "returns no_cashier when Current.cashier is nil" do
    Current.cashier = nil
    result = described_class.new.call({order_code: "O-XXX"})
    expect(result).to eq({error: :no_cashier})
  ensure
    Current.reset
  end
end
```

- [ ] **Step 2: Run the 4 specs to confirm the cashier guard examples fail**

```bash
rtk proxy with-rvm bin/rspec \
  spec/domains/assistant/tools/finish_session_spec.rb \
  spec/domains/assistant/tools/start_queued_session_spec.rb \
  spec/domains/assistant/tools/cancel_queued_customer_spec.rb \
  spec/domains/assistant/tools/add_item_to_order_spec.rb
```

Expected: cashier guard examples fail (returns `{error: "not_found"}` or similar instead of `{error: :no_cashier}`).

- [ ] **Step 3: Add `cashier_required?` to each tool**

In each tool file, add the following line in the class-level declarations section alongside `read?`, `write?`, `trusted?`:

**`app/domains/assistant/services/tools/start_queued_session.rb`**:
```ruby
def self.read?    = false
def self.write?   = true
def self.trusted? = true
def self.cashier_required? = true
```

**`app/domains/assistant/services/tools/finish_session.rb`**:
```ruby
def self.read?    = false
def self.write?   = true
def self.trusted? = false
def self.cashier_required? = true
```

**`app/domains/assistant/services/tools/cancel_queued_customer.rb`**:
```ruby
def self.read?    = false
def self.write?   = true
def self.trusted? = false
def self.cashier_required? = true
```

**`app/domains/assistant/services/tools/add_item_to_order.rb`**:
```ruby
def self.read?    = false
def self.write?   = true
def self.trusted? = true
def self.cashier_required? = true
```

- [ ] **Step 4: Run the 4 specs again to confirm all pass**

```bash
rtk proxy with-rvm bin/rspec \
  spec/domains/assistant/tools/finish_session_spec.rb \
  spec/domains/assistant/tools/start_queued_session_spec.rb \
  spec/domains/assistant/tools/cancel_queued_customer_spec.rb \
  spec/domains/assistant/tools/add_item_to_order_spec.rb
```

Expected: all examples pass.

- [ ] **Step 5: Stage changes**

```bash
rtk git add \
  app/domains/assistant/services/tools/start_queued_session.rb \
  app/domains/assistant/services/tools/finish_session.rb \
  app/domains/assistant/services/tools/cancel_queued_customer.rb \
  app/domains/assistant/services/tools/add_item_to_order.rb \
  spec/domains/assistant/tools/start_queued_session_spec.rb \
  spec/domains/assistant/tools/finish_session_spec.rb \
  spec/domains/assistant/tools/cancel_queued_customer_spec.rb \
  spec/domains/assistant/tools/add_item_to_order_spec.rb
```

---

### Task 3: Expose `cashier_required?` in `ToolRegistry`

**Files:**
- Modify: `app/domains/assistant/services/tool_registry.rb`
- Modify: `spec/domains/assistant/tool_registry_spec.rb`

- [ ] **Step 1: Add failing specs for the cashier column**

In `spec/domains/assistant/tool_registry_spec.rb`, add inside the existing `describe ".tools"` block:

```ruby
it "includes a cashier column marking the 4 guarded tools as 'yes'" do
  cashier_yes = described_class.tools
    .select { |_name, _type, cashier, _desc| cashier == "yes" }
    .map(&:first)
    .to_set

  expect(cashier_yes).to contain_exactly(
    "start_queued_session",
    "finish_session",
    "cancel_queued_customer",
    "add_item_to_order"
  )
end

it "marks all other tools as cashier 'no'" do
  cashier_no = described_class.tools
    .select { |_name, _type, cashier, _desc| cashier == "no" }
    .map(&:first)

  expect(cashier_no).not_to include(
    "start_queued_session", "finish_session",
    "cancel_queued_customer", "add_item_to_order"
  )
  expect(cashier_no).not_to be_empty
end
```

Also add a spec for `tool_catalogs` format (add after the `.tools` describe block):

```ruby
describe ".tool_catalogs" do
  it "includes cashier:yes for guarded tools" do
    catalog = described_class.tool_catalogs
    expect(catalog).to match(/finish_session.*cashier:yes/)
    expect(catalog).to match(/start_queued_session.*cashier:yes/)
  end

  it "includes cashier:no for non-guarded tools" do
    catalog = described_class.tool_catalogs
    expect(catalog).to match(/queue_customer.*cashier:no/)
  end
end
```

- [ ] **Step 2: Run the spec to confirm new examples fail**

```bash
rtk proxy with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb
```

Expected: new cashier column and tool_catalogs examples fail; existing examples still pass.

- [ ] **Step 3: Implement the changes in `ToolRegistry`**

Edit `app/domains/assistant/services/tool_registry.rb` — update the two methods:

```ruby
def tool_catalogs
  tools.map do |name, type, cashier, desc|
    "  #{name.ljust(30)} — #{type.ljust(5)} — cashier:#{cashier.ljust(3)} — #{desc}"
  end.join("\n")
end

def tools
  rows = TOOL_CLASSES.map do |sym, klass|
    type = if klass.read?
             "read"
           elsif klass.trusted?
             "auto"
           else
             "write"
           end
    cashier = klass.cashier_required? ? "yes" : "no"
    [sym.to_s, type, cashier, klass.description.to_s]
  end
  rows.sort_by! { |_name, type, _cashier, _desc| %w[read auto write].index(type) }
end
```

- [ ] **Step 4: Run the full registry spec**

```bash
rtk proxy with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb
```

Expected: all examples pass.

- [ ] **Step 5: Stage changes**

```bash
rtk git add \
  app/domains/assistant/services/tool_registry.rb \
  spec/domains/assistant/tool_registry_spec.rb
```

---

### Task 4: Update `DispatchAgent` prompt

**Files:**
- Modify: `app/domains/assistant/services/dispatch_agent.rb`

- [ ] **Step 1: Add cashier requirement section to the prompt**

In `app/domains/assistant/services/dispatch_agent.rb`, locate the section that ends the tool catalog listing:

```ruby
#{ToolRegistry.tool_catalogs}

## What requires confirmation
```

Insert the following section between the tool catalog and the "What requires confirmation" section:

```ruby
        ## Cashier requirement

        Tools marked `cashier:yes` in the catalog above require an active cashier session
        to be open. If the context makes clear that no cashier is checked in — for example
        staff mentions it, or ActorAgent previously returned a `no_cashier` error — set
        status "pending" with this message:
          "No cashier session is currently open — please check in at the register first,
           then let me know and I'll retry."
        Do not build a prompt or name cashier-required tools in tool_names in this state.
```

- [ ] **Step 2: Run rubocop on the file**

```bash
rtk proxy with-rvm bin/rubocop app/domains/assistant/services/dispatch_agent.rb
```

Fix any offenses before continuing.

- [ ] **Step 3: Stage the change**

```bash
rtk git add app/domains/assistant/services/dispatch_agent.rb
```

---

### Task 5: Update `ActorAgent` prompt

**Files:**
- Modify: `app/domains/assistant/services/actor_agent.rb`

- [ ] **Step 1: Add `no_cashier` to the error handling section**

In `app/domains/assistant/services/actor_agent.rb`, locate the existing error-handling block:

```ruby
        ## Error handling

        If any tool returns an `error` key:
          - Stop immediately. Do not retry with different parameters.
          - Narrate the error clearly to staff in plain language.
          - Do not call any further tools.
        Exception: if your task explicitly says to retry on a specific error, follow those
        instructions exactly once.
```

Add the `no_cashier` case immediately after the generic error rule:

```ruby
        ## Error handling

        If any tool returns an `error` key:
          - Stop immediately. Do not retry with different parameters.
          - Narrate the error clearly to staff in plain language.
          - Do not call any further tools.
        Exception: if your task explicitly says to retry on a specific error, follow those
        instructions exactly once.

        ### Specific error codes

        `no_cashier` — no cashier session is currently open. Tell staff:
          "No cashier session is open — please check in at the register and then retry."
          Stop immediately. Do not retry or call any further tools.
```

- [ ] **Step 2: Run rubocop on the file**

```bash
rtk proxy with-rvm bin/rubocop app/domains/assistant/services/actor_agent.rb
```

Fix any offenses before continuing.

- [ ] **Step 3: Stage the change**

```bash
rtk git add app/domains/assistant/services/actor_agent.rb
```

---

### Task 6: Full regression run and final commit

- [ ] **Step 1: Run all tool specs and the registry spec**

```bash
rtk proxy with-rvm bin/rspec \
  spec/domains/assistant/tools/ \
  spec/domains/assistant/tool_registry_spec.rb
```

Expected: all pass, no regressions.

- [ ] **Step 2: Run rubocop on all changed files**

```bash
rtk proxy with-rvm bin/rubocop \
  app/domains/assistant/services/tools/base.rb \
  app/domains/assistant/services/tools/start_queued_session.rb \
  app/domains/assistant/services/tools/finish_session.rb \
  app/domains/assistant/services/tools/cancel_queued_customer.rb \
  app/domains/assistant/services/tools/add_item_to_order.rb \
  app/domains/assistant/services/tool_registry.rb \
  app/domains/assistant/services/dispatch_agent.rb \
  app/domains/assistant/services/actor_agent.rb
```

Fix any remaining offenses.

- [ ] **Step 3: Commit all staged changes**

All files should already be staged from previous tasks. Commit:

```bash
rtk git commit -m "Guard cashier-required tools behind Current.cashier check"
```
