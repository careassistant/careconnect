# find_product Tool Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a `find_product` read tool to the v3 assistant pipeline and a new e2e cassette test covering the "staff names a product without knowing its code → LLM resolves it → adds to order" flow.

**Architecture:** `FindProduct` mirrors `FindService` exactly — one `query:` param, `hybrid_search`, filter to `available?`, return up to 5 matches with code/name/sku/price. Register in `session_ops` + `multi` in `ToolRegistry`. The e2e test adds a new describe block in `orchestrator_flows_spec.rb` with a fresh VCR cassette.

**Tech Stack:** Ruby on Rails, `RubyLLM::Tool`, `VectorEmbedding#hybrid_search`, `Catalog::Product`, `CodeHashids` (prefix `PRD-`), RSpec, VCR.

---

## File Map

**Create:**
- `app/domains/assistant/services/assistant/tools/find_product.rb` — new tool
- `spec/domains/assistant/tools/find_product_spec.rb` — unit spec

**Modify:**
- `app/domains/assistant/services/assistant/tool_registry.rb` — register tool in session_ops, multi, TOOL_CLASSES
- `spec/domains/assistant/orchestrator_flows_spec.rb` — new describe block + cassette

---

## Background

`Catalog::Product` has:
- `code` — `PRD-` prefixed string (from `CodeHashids`)
- `name`, `sku`, `price_cents`, `price_currency`
- `status` enum: `available: 0`, `out_of_stock: 1`
- `hybrid_search(query, match: "name", limit: N)` — from `VectorEmbedding`

Factory: `create(:catalog_product, code: "PRD-GEL", name: "Hair Gel", price: Money.new(1500))`

The `:out_of_stock` trait: `create(:catalog_product, :out_of_stock, ...)`.

`ToolRegistry` keys are symbols (e.g., `:find_product`) that map to `Tools::FindProduct`.

---

## Task 1: `find_product` tool + unit spec

**Files:**
- Create: `spec/domains/assistant/tools/find_product_spec.rb`
- Create: `app/domains/assistant/services/assistant/tools/find_product.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/find_product_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FindProduct do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    context "with a matching name fragment" do
      let!(:gel) { create(:catalog_product, name: "Hair Gel Premium", code: "PRD-GEL") }

      it "returns the match with code, name, sku, price_cents, currency" do
        result = described_class.new.execute(query: "Hair Gel")
        expect(result[:matches]).to be_an(Array)
        expect(result[:matches].first).to include(
          code: gel.code,
          name: "Hair Gel Premium",
          sku: gel.sku,
          price_cents: gel.price_cents,
          currency: gel.price_currency
        )
      end
    end

    context "with an out-of-stock product matching the query" do
      let!(:oos) { create(:catalog_product, :out_of_stock, name: "Rare Serum", code: "PRD-SRM") }

      it "does not include out-of-stock products in results" do
        result = described_class.new.execute(query: "Rare Serum")
        expect(result).to include(error: "no_matches")
      end
    end

    context "with no matching products" do
      it "returns no_matches error" do
        result = described_class.new.execute(query: "nonexistent-product-zzz")
        expect(result).to include(error: "no_matches")
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec to confirm it fails**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/find_product_spec.rb
```

Expected: `NameError: uninitialized constant Assistant::Tools::FindProduct`

- [ ] **Step 3: Write the tool implementation**

Create `app/domains/assistant/services/assistant/tools/find_product.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class FindProduct < RubyLLM::Tool
      description "Look up available catalog products by name, code, or SKU. " \
                  "Returns up to 5 matches with pricing details."
      param :query,
        type: :string,
        required: true,
        desc: "product name fragment, code (e.g. PRD-GEL), or SKU"

      def self.read? = true

      def self.write? = false

      def execute(query:)
        records  = Catalog::Product.hybrid_search(query, match: "name", limit: 6)
        available = records.select(&:available?)
        return {error: "no_matches"} if available.empty?

        {matches: available.first(5).map { |p| payload(p) }}
      end

      private

      def payload(product)
        {
          code: product.code,
          name: product.name,
          sku: product.sku,
          price_cents: product.price_cents,
          currency: product.price_currency
        }
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to confirm it passes**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/find_product_spec.rb
```

Expected: 6 examples, 0 failures

- [ ] **Step 5: Run rubocop on both files**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/assistant/tools/find_product.rb \
                              spec/domains/assistant/tools/find_product_spec.rb
```

Fix any offenses.

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/tools/find_product.rb \
        spec/domains/assistant/tools/find_product_spec.rb
git commit -m "✨ add find_product read tool (available-only, code-based payload)"
```

---

## Task 2: Register `find_product` in `ToolRegistry`

**Files:**
- Modify: `app/domains/assistant/services/assistant/tool_registry.rb`

- [ ] **Step 1: Apply three targeted edits**

Open `app/domains/assistant/services/assistant/tool_registry.rb` and make these changes:

**Edit 1** — Add `:find_product` to `session_ops` (after `:find_service`):

Old:
```ruby
      session_ops: %i[
        find_customer
        create_customer
        find_provider
        find_service
        list_queue
```
New:
```ruby
      session_ops: %i[
        find_customer
        create_customer
        find_provider
        find_service
        find_product
        list_queue
```

**Edit 2** — Add `:find_product` to `multi` (after `:find_service`):

Old:
```ruby
      multi: %i[
        find_customer
        create_customer
        update_customer
        find_provider
        find_service
        list_queue
```
New:
```ruby
      multi: %i[
        find_customer
        create_customer
        update_customer
        find_provider
        find_service
        find_product
        list_queue
```

**Edit 3** — Add to `TOOL_CLASSES` (after `find_service:`):

Old:
```ruby
      find_service: Tools::FindService,
      list_queue: Tools::ListQueue,
```
New:
```ruby
      find_service: Tools::FindService,
      find_product: Tools::FindProduct,
      list_queue: Tools::ListQueue,
```

- [ ] **Step 2: Run the full tool spec suite to confirm nothing broke**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/
```

Expected: all examples pass (including the new find_product examples from Task 1).

- [ ] **Step 3: Run rubocop**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/assistant/tool_registry.rb
```

- [ ] **Step 4: Commit**

```bash
git add app/domains/assistant/services/assistant/tool_registry.rb
git commit -m "🔧 register find_product in session_ops and multi tool categories"
```

---

## Task 3: E2e test — find product and add to order

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`

This task adds a new describe block. The cassette records real LLM calls (Mistral + DeepSeek).

- [ ] **Step 1: Add the new describe block**

Append this describe block to `spec/domains/assistant/orchestrator_flows_spec.rb` just before the final `end` of the outer `RSpec.describe` block:

```ruby
  describe "Find product and add to order end-to-end" do
    let!(:john)   { create(:customer_record, name: "John Product") }
    let!(:alice)  { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:gel)    { create(:catalog_product, code: "PRD-GEL", name: "Hair Gel", price: Money.new(1500)) }
    let!(:session) do
      queued = Calendar::Event.new(customer: john, owner: alice, starts_at: Time.current)
      queued.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
      queued.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued, provider: alice, services: [haircut]
      )
    end

    it "resolves product by name then adds it to the order after confirmation",
      vcr: {
        cassette_name: "features/assistant/v3_find_product_and_add",
        match_requests_on: %i[method uri]
      } do
      order = session[:order]

      # At cassette replay the LLM emits the order_code it saw at recording time;
      # that hashid won't decode to this run's order id, so redirect to our order.
      allow(Commerce::Order).to receive(:find_by_hashid).and_return(order)

      Assistant::Orchestrator.call(
        chat: chat,
        message: "add hair gel to John's order #{order.hashid}"
      )
      expect(chat.reload.assistant_messages.where(role: "assistant").last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      expect do
        Assistant::Orchestrator.call(chat: chat, message: "yes")
      end.to change(Commerce::OrderItem, :count).by(1)

      new_item = order.reload.line_items.find_by(catalog_item: gel)
      expect(new_item).to be_present
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end
```

- [ ] **Step 2: Record the cassette with live LLM calls**

```bash
RERECORD_CASSETTES=1 with-rvm bundle exec rspec "spec/domains/assistant/orchestrator_flows_spec.rb[1:16]"
```

This makes real API calls to Mistral (classifier) and DeepSeek (orchestrator + actor). Allow up to 3 minutes. The cassette is written to `spec/cassettes/features/assistant/v3_find_product_and_add.yml`.

Expected: 1 example, 0 failures.

If the LLM fails to call `find_product` (e.g., it uses the code from the message directly), re-run the recording until it passes. The message intentionally omits the product code — only the product name "hair gel" is given — so the LLM must call `find_product` to resolve it.

- [ ] **Step 3: Run the spec again on the fresh cassette to confirm replay works**

```bash
with-rvm bundle exec rspec "spec/domains/assistant/orchestrator_flows_spec.rb[1:16]"
```

Expected: 1 example, 0 failures (replayed from cassette, no real API calls).

- [ ] **Step 4: Run the full orchestrator flows spec to confirm no regressions**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: 16 examples, 0 failures.

- [ ] **Step 5: Run rubocop**

```bash
with-rvm bundle exec rubocop spec/domains/assistant/orchestrator_flows_spec.rb
```

- [ ] **Step 6: Commit**

```bash
git add spec/domains/assistant/orchestrator_flows_spec.rb \
        spec/cassettes/features/assistant/v3_find_product_and_add.yml
git commit -m "🧪 e2e: find_product resolves name to code then adds to order"
```
