# AddItemToOrder Tool Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a new `AddItemToOrder` tool to the v3 orchestrator that appends catalog services and/or products to a non-terminal order in a single LLM tool call.

**Architecture:** A new `RubyLLM::Tool` subclass resolves an order by hashid, validates it is modifiable, resolves catalog items by code, and adds them via `order.line_items.add_catalog_item`. The tool is registered in `ToolRegistry` under `session_ops` and `multi`. An end-to-end VCR cassette covers the two-turn confirm flow.

**Tech Stack:** Ruby on Rails, RubyLLM::Tool, Commerce::Order + OrderItem (ActiveRecord), Catalog::Service + Catalog::Product, RSpec + FactoryBot, VCR

---

## File Map

| Action | Path | Responsibility |
|---|---|---|
| Create | `app/domains/assistant/services/assistant/tools/add_item_to_order.rb` | Tool implementation |
| Modify | `app/domains/assistant/services/assistant/tool_registry.rb` | Register new tool |
| Create | `spec/domains/assistant/tools/add_item_to_order_spec.rb` | Unit spec |
| Modify | `spec/domains/assistant/tool_registry_spec.rb` | Registry assertions |
| Modify (done) | `spec/domains/assistant/orchestrator_flows_spec.rb` | E2e flow (already added) |

---

## Task 1: Write the failing unit spec

**Files:**
- Create: `spec/domains/assistant/tools/add_item_to_order_spec.rb`

- [ ] **Step 1.1: Create the spec file**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::AddItemToOrder do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
  end

  describe "#execute" do
    let!(:john)   { create(:customer_record, name: "John Active") }
    let!(:alice)  { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:gel)    { create(:catalog_product, code: "PRD-GEL", name: "Hair Gel", price: Money.new(1500)) }
    let!(:order) do
      queued = Calendar::Event.new(customer: john, owner: alice, starts_at: Time.current)
      queued.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
      queued.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued, provider: alice, services: [haircut]
      )[:order]
    end

    def run(**kwargs)
      described_class.new.execute(**kwargs)
    end

    it "returns not_found for an unknown order_code" do
      result = run(order_code: "O-INVALID")
      expect(result).to include(error: "not_found")
    end

    it "returns order_not_modifiable for a completed order" do
      order.update_columns(status: "completed")
      result = run(order_code: order.hashid, service_codes: ["HAIRCUT"])
      expect(result).to include(error: "order_not_modifiable")
    end

    it "returns no_items when both arrays are empty" do
      result = run(order_code: order.hashid)
      expect(result).to include(error: "no_items")
    end

    it "returns service_not_found for an unknown service code" do
      result = run(order_code: order.hashid, service_codes: ["NOSUCH"])
      expect(result).to include(error: "service_not_found", codes: ["NOSUCH"])
    end

    it "returns product_not_found for an unknown product code" do
      result = run(order_code: order.hashid, product_codes: ["NOSUCH"])
      expect(result).to include(error: "product_not_found", codes: ["NOSUCH"])
    end

    it "adds a service to the order" do
      facial = create(:catalog_service, code: "FACIAL", name: "Facial")
      expect {
        run(order_code: order.hashid, service_codes: ["FACIAL"])
      }.to change { order.reload.line_items.count }.by(1)
      expect(order.line_items.find_by(catalog_item: facial).unit_qty).to eq(1)
    end

    it "adds a product to the order" do
      expect {
        run(order_code: order.hashid, product_codes: ["PRD-GEL"])
      }.to change { order.reload.line_items.count }.by(1)
      expect(order.line_items.find_by(catalog_item: gel).unit_qty).to eq(1)
    end

    it "respects unit_qty" do
      run(order_code: order.hashid, product_codes: ["PRD-GEL"], unit_qty: 3)
      expect(order.reload.line_items.find_by(catalog_item: gel).unit_qty).to eq(3)
    end

    it "adds a service and a product in one call" do
      facial = create(:catalog_service, code: "FACIAL", name: "Facial")
      expect {
        run(order_code: order.hashid, service_codes: ["FACIAL"], product_codes: ["PRD-GEL"])
      }.to change { order.reload.line_items.count }.by(2)
    end

    it "returns order_code, added items summary, and updated total_cents" do
      result = run(order_code: order.hashid, product_codes: ["PRD-GEL"], unit_qty: 2)
      expect(result[:order_code]).to eq(order.hashid)
      expect(result[:added]).to contain_exactly(
        hash_including(name: "Hair Gel", qty: 2)
      )
      expect(result[:total_cents]).to be > 0
    end
  end
end
```

- [ ] **Step 1.2: Run the spec and verify it fails with NameError**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/add_item_to_order_spec.rb
```

Expected: all examples fail with `uninitialized constant Assistant::Tools::AddItemToOrder`

- [ ] **Step 1.3: Commit the spec**

```bash
git add spec/domains/assistant/tools/add_item_to_order_spec.rb
git commit -m "test: failing spec for AddItemToOrder tool"
```

---

## Task 2: Implement the AddItemToOrder tool

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/add_item_to_order.rb`

- [ ] **Step 2.1: Create the tool file**

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class AddItemToOrder < RubyLLM::Tool
      description "Add services and/or products to an existing order. " \
                  "Pass the order code (e.g. O-abc123) with at least one of service_codes or product_codes."

      param :order_code,
        type: :string,
        required: true,
        desc: "Order hashid, e.g. O-abc123"
      param :service_codes,
        type: :array,
        required: false,
        desc: "Service codes to add (e.g. [\"HAIRCUT\"])"
      param :product_codes,
        type: :array,
        required: false,
        desc: "Product codes to add (e.g. [\"PRD-GEL\"])"
      param :unit_qty,
        type: :integer,
        required: false,
        desc: "Quantity applied to every item in this call (default: 1)"

      def self.read?  = false
      def self.write? = true

      def execute(order_code:, service_codes: [], product_codes: [], unit_qty: 1)
        order = begin
          Commerce::Order.find_by_hashid(order_code)
        rescue ActiveRecord::RecordNotFound
          return {error: "not_found"}
        end

        return {error: "order_not_modifiable", status: order.status} unless order.modifiable?

        svc_codes = Array(service_codes)
        prd_codes = Array(product_codes)

        return {error: "no_items"} if svc_codes.empty? && prd_codes.empty?

        services = resolve_catalog(Catalog::Service, svc_codes, :service_not_found)
        return services if services.is_a?(Hash)

        products = resolve_catalog(Catalog::Product, prd_codes, :product_not_found)
        return products if products.is_a?(Hash)

        qty = [unit_qty.to_i, 1].max
        added = (services + products).map do |record|
          order.line_items.add_catalog_item(record, unit_qty: qty)
        end

        order.save!

        {
          order_code: order.hashid,
          added: added.map { |li| {name: li.description, qty: li.unit_qty, amount_cents: li.amount_cents} },
          total_cents: order.total_cents
        }
      end

      private

      def resolve_catalog(klass, codes, error_key)
        return [] if codes.empty?

        records = klass.where(code: codes)
        missing = codes - records.pluck(:code)
        return {error: error_key.to_s, codes: missing} if missing.any?

        records.to_a
      end
    end
  end
end
```

- [ ] **Step 2.2: Run the unit spec and verify all examples pass**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/add_item_to_order_spec.rb
```

Expected: all 11 examples pass

- [ ] **Step 2.3: Run rubocop on the new tool file**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/assistant/tools/add_item_to_order.rb
```

Fix any offenses before committing.

- [ ] **Step 2.4: Commit**

```bash
git add app/domains/assistant/services/assistant/tools/add_item_to_order.rb
git commit -m "feat: AddItemToOrder tool — adds catalog items to an existing order"
```

---

## Task 3: Register the tool in ToolRegistry and update the registry spec

**Files:**
- Modify: `app/domains/assistant/services/assistant/tool_registry.rb`
- Modify: `spec/domains/assistant/tool_registry_spec.rb`

- [ ] **Step 3.1: Update the failing assertions in tool_registry_spec.rb first**

Change the two affected assertions so they describe the post-registration state (the spec will fail until the registry is updated):

In `spec/domains/assistant/tool_registry_spec.rb`, update:

```ruby
# Replace this:
context "category :session_ops, gate :open" do
  it "returns 9 session_ops tools" do
    tools = described_class.for(category: :session_ops, gate: :open)
    expect(tools).to contain_exactly(
      Assistant::Tools::FindCustomer,
      Assistant::Tools::FindProvider,
      Assistant::Tools::FindService,
      Assistant::Tools::ListQueue,
      Assistant::Tools::ListAvailableProviders,
      Assistant::Tools::FindActiveSession,
      Assistant::Tools::QueueCustomer,
      Assistant::Tools::StartQueuedSession,
      Assistant::Tools::FinishSession
    )
  end
end

# With this:
context "category :session_ops, gate :open" do
  it "returns 10 session_ops tools including add_item_to_order" do
    tools = described_class.for(category: :session_ops, gate: :open)
    expect(tools).to contain_exactly(
      Assistant::Tools::FindCustomer,
      Assistant::Tools::FindProvider,
      Assistant::Tools::FindService,
      Assistant::Tools::ListQueue,
      Assistant::Tools::ListAvailableProviders,
      Assistant::Tools::FindActiveSession,
      Assistant::Tools::QueueCustomer,
      Assistant::Tools::StartQueuedSession,
      Assistant::Tools::FinishSession,
      Assistant::Tools::AddItemToOrder
    )
  end
end
```

And update the multi tool count:

```ruby
# Replace this:
context "category :multi, gate :open" do
  it "returns all 14 tools (existing 11 + 3 report tools)" do
    tools = described_class.for(category: :multi, gate: :open)
    expect(tools.size).to eq(14)
  end
end

# With this:
context "category :multi, gate :open" do
  it "returns all 15 tools" do
    tools = described_class.for(category: :multi, gate: :open)
    expect(tools.size).to eq(15)
  end
end
```

- [ ] **Step 3.2: Run the registry spec and confirm the two changed examples fail**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tool_registry_spec.rb
```

Expected: the `session_ops, gate :open` and `multi, gate :open` examples fail; all others pass.

- [ ] **Step 3.3: Update tool_registry.rb**

In `app/domains/assistant/services/assistant/tool_registry.rb`:

Add `:add_item_to_order` to `session_ops` and `multi` in `CATEGORY_TOOLS`, and add the class mapping to `TOOL_CLASSES`:

```ruby
CATEGORY_TOOLS = {
  customer_ops: %i[find_customer create_customer update_customer],
  session_ops: %i[
    find_customer
    find_provider
    find_service
    list_queue
    list_available_providers
    find_active_session
    queue_customer
    start_queued_session
    finish_session
    add_item_to_order
  ],
  multi: %i[
    find_customer
    create_customer
    update_customer
    find_provider
    find_service
    list_queue
    list_available_providers
    find_active_session
    queue_customer
    start_queued_session
    finish_session
    add_item_to_order
    count_walk_ins_today
    count_new_customers_today
    orders_summary_today
  ],
  report: %i[
    list_queue
    count_walk_ins_today
    count_new_customers_today
    orders_summary_today
  ],
  out_of_scope: []
}.freeze

TOOL_CLASSES = {
  find_customer: Tools::FindCustomer,
  create_customer: Tools::CreateCustomer,
  update_customer: Tools::UpdateCustomer,
  find_provider: Tools::FindProvider,
  find_service: Tools::FindService,
  list_queue: Tools::ListQueue,
  list_available_providers: Tools::ListAvailableProviders,
  find_active_session: Tools::FindActiveSession,
  queue_customer: Tools::QueueCustomer,
  start_queued_session: Tools::StartQueuedSession,
  finish_session: Tools::FinishSession,
  add_item_to_order: Tools::AddItemToOrder,
  count_walk_ins_today: Tools::CountWalkInsToday,
  count_new_customers_today: Tools::CountNewCustomersToday,
  orders_summary_today: Tools::OrdersSummaryToday
}.freeze
```

- [ ] **Step 3.4: Run the registry spec and verify all examples pass**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tool_registry_spec.rb
```

Expected: all 7 examples pass.

- [ ] **Step 3.5: Run rubocop on the modified registry file**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/assistant/tool_registry.rb
```

- [ ] **Step 3.6: Commit**

```bash
git add app/domains/assistant/services/assistant/tool_registry.rb \
        spec/domains/assistant/tool_registry_spec.rb
git commit -m "feat: register AddItemToOrder in ToolRegistry (session_ops + multi)"
```

---

## Task 4: Record the VCR cassette and verify the e2e test

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb` (cassette recording only)

The e2e spec `"Add item to existing order end-to-end"` was already added to `orchestrator_flows_spec.rb` during design. It needs a recorded VCR cassette to pass on subsequent runs.

- [ ] **Step 4.1: Record the cassette**

The cassette will be saved to `spec/cassettes/features/assistant/v3_add_item_to_order.yml`. Run with `RERECORD_CASSETTES=1` to allow live API calls:

```bash
RERECORD_CASSETTES=1 with-rvm bundle exec rspec \
  spec/domains/assistant/orchestrator_flows_spec.rb \
  -e "adds a product to John's in-progress order after confirmation"
```

Expected: PASS on first recording run. A new file appears at `spec/cassettes/features/assistant/v3_add_item_to_order.yml`.

> **If the test fails on the first live run:** The most likely cause is the orchestrator not triggering a confirm gate for this write operation. Check the last assistant message — if it doesn't match `/confirm/i`, the orchestrator prompt may need the new tool listed in the confirmation guidance. Inspect `app/domains/assistant/services/assistant/prompt_builder.rb` and add `add_item_to_order` alongside the other write tools if needed.

- [ ] **Step 4.2: Run the e2e test against the cassette to verify replay**

```bash
with-rvm bundle exec rspec \
  spec/domains/assistant/orchestrator_flows_spec.rb \
  -e "adds a product to John's in-progress order after confirmation"
```

Expected: PASS (cassette replay, no live API calls).

- [ ] **Step 4.3: Run the full orchestrator_flows_spec to check for regressions**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: all examples pass.

- [ ] **Step 4.4: Commit cassette and any prompt_builder change**

```bash
git add spec/cassettes/features/assistant/v3_add_item_to_order.yml
# If prompt_builder.rb was changed, add it too:
# git add app/domains/assistant/services/assistant/prompt_builder.rb
git commit -m "test: record VCR cassette for add_item_to_order e2e flow"
```

---

## Task 5: Final sweep

- [ ] **Step 5.1: Run the full assistant spec suite**

```bash
with-rvm bundle exec rspec spec/domains/assistant/
```

Expected: all examples pass, no regressions.

- [ ] **Step 5.2: Run rubocop on all changed files**

```bash
with-rvm bundle exec rubocop \
  app/domains/assistant/services/assistant/tools/add_item_to_order.rb \
  app/domains/assistant/services/assistant/tool_registry.rb
```

Expected: no offenses.
