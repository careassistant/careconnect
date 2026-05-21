# v3 Lifecycle Completion Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close the two lifecycle gaps in v3: queued customers can be promoted to in-session via a new `start_queued_session` tool (replacing `start_walk_in_session`), and `finish_session` is reachable via the new `find_active_session` read tool.

**Architecture:** Sessions now follow a single canonical lifecycle (`:upcoming → :in_session → :occured`) via composition: `queue_customer` → `start_queued_session` → `finish_session`. `start_walk_in_session` and `SessionOrchestrator.start!` are removed entirely. The LLM emits the queue+start chain as two tool_use blocks in one confirmed turn.

**Tech Stack:** Ruby on Rails 8, ruby_llm 1.14.1 + ruby_llm-schema, Mistral Small (classifier), DeepSeek v4 Pro (orchestrator), VectorEmbedding+hybrid_search, RSpec + VCR + FactoryBot.

**Spec:** `docs/superpowers/specs/2026-05-21-v3-lifecycle-completion-design.md`

---

## File structure

### Files to create

```
app/domains/assistant/services/assistant/tools/
├── find_active_session.rb               Assistant::Tools::FindActiveSession (read)
└── start_queued_session.rb              Assistant::Tools::StartQueuedSession (write)

spec/domains/assistant/tools/
├── find_active_session_spec.rb
└── start_queued_session_spec.rb

spec/cassettes/features/assistant/
└── v3_find_active_session.yml           (new e2e cassette)
```

### Files to modify

| File | Change |
|---|---|
| `app/domains/assistant/services/assistant/session_orchestrator.rb` | Add `start_from_queue!(event:, provider:, services:)` method; delete `start!` |
| `app/domains/assistant/services/assistant/tool_registry.rb` | Add find_active_session + start_queued_session; remove start_walk_in_session |
| `app/domains/assistant/services/assistant/prompt_builder.rb` | Rewrite Walk-in flow section to Session lifecycle section |
| `spec/domains/assistant/session_orchestrator_spec.rb` | Add `.start_from_queue!` examples; remove `.start!` example (when deleted) |
| `spec/domains/assistant/tool_registry_spec.rb` | Update `:session_ops` + `:multi` tool lists; swap start_walk_in for start_queued; add find_active_session |
| `spec/domains/assistant/prompt_builder_spec.rb` | Update walk-in assertions to lifecycle assertions |
| `spec/domains/assistant/orchestrator_flows_spec.rb` | Update 3 cassettes; flip 1 pending→it; add 1 new example |

### Files to delete

| File | Reason |
|---|---|
| `app/domains/assistant/services/assistant/tools/start_walk_in_session.rb` | Replaced by start_queued_session composition |
| `spec/domains/assistant/tools/start_walk_in_session_spec.rb` | Tool deleted |

### Cassettes — re-record / new / delete

| Cassette | Action |
|---|---|
| `spec/cassettes/features/assistant/v3_walk_in.yml` | Re-record (LLM now emits queue+start chain) |
| `spec/cassettes/features/assistant/v3_start_queued_session.yml` | Re-record (was pending; now flips to it with new tool) |
| `spec/cassettes/features/assistant/v3_finish_session.yml` | Re-record (LLM uses find_active_session; drop Calendar::Event stub) |
| `spec/cassettes/features/assistant/v3_walk_in_busy.yml` | Unchanged (uses queue_customer only) |
| `spec/cassettes/features/assistant/v3_queue_customer.yml` | Unchanged |
| `spec/cassettes/features/assistant/v3_find_active_session.yml` | NEW |

---

## Convention notes

- `with-rvm` prefix for every Ruby command.
- TDD: failing spec first, run red, implement, run green, then stage.
- Stage only with `git add`. The user runs the actual `git commit`.
- Multi-tenancy: `acme-test-01` active in tests automatically.
- LLM-touching tasks need `MISTRAL_API_KEY` AND `DEEPSEEK_API_KEY` for cassette recording. Replay needs neither.

---

## Task 1: `Assistant::Tools::FindActiveSession` (Gap 2 — additive)

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/find_active_session.rb`
- Create: `spec/domains/assistant/tools/find_active_session_spec.rb`
- Modify: `app/domains/assistant/services/assistant/tool_registry.rb`
- Modify: `spec/domains/assistant/tool_registry_spec.rb`

Pure additive task. No tools removed yet. Suite stays green.

- [ ] **Step 1: Write the failing tool spec**

Create `spec/domains/assistant/tools/find_active_session_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FindActiveSession do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    let!(:john)    { create(:customer_record, name: "John Smith") }
    let!(:alice)   { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }

    context "with no active session" do
      it "returns no_active_session error" do
        result = described_class.new.execute(customer_id: john.id)
        expect(result).to include(error: "no_active_session")
      end
    end

    context "with customer in an active session" do
      let!(:session) do
        Assistant::SessionOrchestrator.start!(
          customer: john, provider: alice, services: [haircut]
        )
      end

      it "returns event_id, event_code, provider info, started_at" do
        result = described_class.new.execute(customer_id: john.id)
        expect(result[:event_id]).to eq(session[:event].id)
        expect(result[:event_code]).to eq(session[:event].hashid)
        expect(result[:provider_name]).to eq("Alice Cruz")
        expect(result[:provider_code]).to eq(alice.code)
        expect(result[:started_at]).to be_present
      end

      it "does not return :error key on success" do
        result = described_class.new.execute(customer_id: john.id)
        expect(result).not_to have_key(:error)
      end
    end

    context "with unknown customer_id" do
      it "returns customer_not_found" do
        result = described_class.new.execute(customer_id: 0)
        expect(result).to include(error: "customer_not_found")
      end
    end
  end
end
```

- [ ] **Step 2: Run, expect failure**

```
with-rvm bin/rspec spec/domains/assistant/tools/find_active_session_spec.rb
```

Expected: FAIL with `uninitialized constant Assistant::Tools::FindActiveSession`.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/find_active_session.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class FindActiveSession < RubyLLM::Tool
      description "Return the customer's active in-session event, if any. " \
                  "Use before finish_session to look up the event_id."
      param :customer_id, type: :integer, required: true

      def self.read?  = true
      def self.write? = false

      def execute(customer_id:)
        customer = Customer::Record.find_by(id: customer_id)
        return { error: "customer_not_found" } unless customer

        event = Calendar::Event.status_in_session.where(customer: customer).first
        return { error: "no_active_session" } unless event

        {
          event_id:      event.id,
          event_code:    event.hashid,
          provider_code: event.owner.respond_to?(:code) ? event.owner.code : nil,
          provider_name: event.owner.respond_to?(:full_name) ? event.owner.full_name : nil,
          started_at:    event.starts_at.iso8601,
          service_names: extract_service_names(event)
        }.compact
      end

      private

      def extract_service_names(event)
        return [] unless event.respond_to?(:services)

        event.services.map(&:name)
      rescue StandardError
        []
      end
    end
  end
end
```

- [ ] **Step 4: Run tool spec, expect green**

```
with-rvm bin/rspec spec/domains/assistant/tools/find_active_session_spec.rb
```

Expected: 8 examples PASS.

If `Calendar::Event` doesn't have a `services` association, the spec still passes — `service_names` is `[]` due to the rescue. Don't add the association just for this; the LLM doesn't need it strictly.

- [ ] **Step 5: Update ToolRegistry spec FIRST**

Open `spec/domains/assistant/tool_registry_spec.rb`. Update the existing `:session_ops + :closed`, `:session_ops + :open`, and `:multi` contexts:

```ruby
context "category :session_ops, gate :closed" do
  it "returns read-side session tools including find_active_session" do
    tools = described_class.for(category: :session_ops, gate: :closed)
    expect(tools).to contain_exactly(
      Assistant::Tools::FindCustomer,
      Assistant::Tools::FindProvider,
      Assistant::Tools::FindService,
      Assistant::Tools::ListQueue,
      Assistant::Tools::ListAvailableProviders,
      Assistant::Tools::FindActiveSession
    )
  end
end

context "category :session_ops, gate :open" do
  it "returns all 9 session_ops tools" do
    tools = described_class.for(category: :session_ops, gate: :open)
    expect(tools).to contain_exactly(
      Assistant::Tools::FindCustomer,
      Assistant::Tools::FindProvider,
      Assistant::Tools::FindService,
      Assistant::Tools::ListQueue,
      Assistant::Tools::ListAvailableProviders,
      Assistant::Tools::FindActiveSession,
      Assistant::Tools::QueueCustomer,
      Assistant::Tools::StartWalkInSession,
      Assistant::Tools::FinishSession
    )
  end
end

context "category :multi, gate :open" do
  it "returns all 11 tools" do
    tools = described_class.for(category: :multi, gate: :open)
    expect(tools.size).to eq(11)
  end
end
```

- [ ] **Step 6: Run registry spec, expect failures**

```
with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb
```

Expected: 3 failures (the tools list comparisons).

- [ ] **Step 7: Update ToolRegistry to register find_active_session**

Edit `app/domains/assistant/services/assistant/tool_registry.rb`. Add `find_active_session` to `:session_ops` and `:multi`; add it to `TOOL_CLASSES`:

```ruby
CATEGORY_TOOLS = {
  customer_ops: %i[find_customer create_customer update_customer],
  session_ops:  %i[find_customer find_provider find_service list_queue
                   list_available_providers find_active_session
                   queue_customer start_walk_in_session finish_session],
  multi:        %i[find_customer create_customer update_customer
                   find_provider find_service list_queue list_available_providers
                   find_active_session
                   queue_customer start_walk_in_session finish_session],
  out_of_scope: []
}.freeze

TOOL_CLASSES = {
  find_customer:            Assistant::Tools::FindCustomer,
  create_customer:          Assistant::Tools::CreateCustomer,
  update_customer:          Assistant::Tools::UpdateCustomer,
  find_provider:            Assistant::Tools::FindProvider,
  find_service:             Assistant::Tools::FindService,
  list_queue:               Assistant::Tools::ListQueue,
  list_available_providers: Assistant::Tools::ListAvailableProviders,
  find_active_session:      Assistant::Tools::FindActiveSession,
  queue_customer:           Assistant::Tools::QueueCustomer,
  start_walk_in_session:    Assistant::Tools::StartWalkInSession,
  finish_session:           Assistant::Tools::FinishSession
}.freeze
```

(StartWalkInSession stays registered — removal is Task 5.)

- [ ] **Step 8: Run registry spec green**

```
with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb
```

Expected: all PASS.

- [ ] **Step 9: Full assistant suite sanity**

```
with-rvm bin/rspec spec/domains/assistant/
```

Expected: green (modulo the 2 pre-existing pending: leak watchdog + Test B gap). The new tool is purely additive — nothing else should change behavior.

- [ ] **Step 10: Rubocop**

```
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/tools/find_active_session.rb \
  app/domains/assistant/services/assistant/tool_registry.rb \
  spec/domains/assistant/tools/find_active_session_spec.rb \
  spec/domains/assistant/tool_registry_spec.rb
```

- [ ] **Step 11: Stage**

```
git add app/domains/assistant/services/assistant/tools/find_active_session.rb \
        spec/domains/assistant/tools/find_active_session_spec.rb \
        app/domains/assistant/services/assistant/tool_registry.rb \
        spec/domains/assistant/tool_registry_spec.rb
```

Suggested commit: `✨ Tools::FindActiveSession (read, lookup in-session event by customer)`

---

## Task 2: `Assistant::SessionOrchestrator.start_from_queue!` (companion method)

**Files:**
- Modify: `app/domains/assistant/services/assistant/session_orchestrator.rb`
- Modify: `spec/domains/assistant/session_orchestrator_spec.rb`

Pure additive — `start!` stays for now. Both methods coexist temporarily.

- [ ] **Step 1: Read the current `start!` for order-creation pattern**

Open `app/domains/assistant/services/assistant/session_orchestrator.rb`. Note the body of `start!`. The order-creation logic (after `Calendar::Event.enqueue_and_start!`) — the AR steps that build the order, attach line items, and walk it through `:pending → :confirmed → :in_progress` — is what we lift into `start_from_queue!`. Read it carefully.

- [ ] **Step 2: Write the failing companion spec**

In `spec/domains/assistant/session_orchestrator_spec.rb`, add a new describe block:

```ruby
describe ".start_from_queue!" do
  let(:customer) { create(:customer_record, name: "John Smith") }
  let(:provider) { create(:provider_profile, name: "Alice Cruz") }
  let(:service)  { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
  let(:queued_event) do
    event = Calendar::Event.new(customer: customer, owner: Organization.current,
                                 starts_at: Time.current)
    event.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
    event.save!(context: :queue)
    event
  end

  it "promotes the event to :in_session in place (preserves event_id)" do
    original_id = queued_event.id
    result = described_class.start_from_queue!(event: queued_event,
                                                provider: provider,
                                                services: [service])
    expect(result[:event].id).to eq(original_id)
    expect(result[:event].reload.status.to_s).to eq("in_session")
  end

  it "sets the provider as the event owner" do
    result = described_class.start_from_queue!(event: queued_event,
                                                provider: provider,
                                                services: [service])
    expect(result[:event].owner).to eq(provider)
  end

  it "creates a Commerce::Order linked to the event with :in_progress status" do
    expect {
      described_class.start_from_queue!(event: queued_event,
                                         provider: provider,
                                         services: [service])
    }.to change(Commerce::Order, :count).by(1)

    order = Commerce::Order.last
    expect(order.status.to_s).to eq("in_progress")
    expect(order.created_by).to eq(queued_event)
  end

  it "returns event, order, customer, provider keys" do
    result = described_class.start_from_queue!(event: queued_event,
                                                provider: provider,
                                                services: [service])
    expect(result.keys).to contain_exactly(:event, :order, :customer, :provider)
  end
end
```

- [ ] **Step 3: Run, expect failure**

```
with-rvm bin/rspec spec/domains/assistant/session_orchestrator_spec.rb -e "start_from_queue"
```

Expected: FAIL with `NoMethodError: undefined method 'start_from_queue!'`.

- [ ] **Step 4: Implement `start_from_queue!`**

Add to `app/domains/assistant/services/assistant/session_orchestrator.rb` (keep existing `start!` and `finish!` methods unchanged):

```ruby
def self.start_from_queue!(event:, provider:, services:)
  ActiveRecord::Base.transaction do
    event.update!(owner: provider, status: :in_session, starts_at: Time.zone.now)

    order = build_order_for(event)
    services.each { |service| build_line_item(order, service) }
    advance_order_to_in_progress!(order)

    { event: event, order: order, customer: event.customer, provider: provider }
  end
end
```

You'll need to extract `build_order_for`, `build_line_item`, and `advance_order_to_in_progress!` from the existing `start!` method's body — OR call them inline if `start!` already uses helpers. Read `start!` first to see its exact shape and reuse its order-creation idioms verbatim.

If `start!` has the order-creation logic inlined (not factored into helpers), DO NOT refactor `start!` — just copy the relevant lines into `start_from_queue!`. We'll delete `start!` entirely in Task 5, so cleanup happens then.

- [ ] **Step 5: Run companion spec, expect green**

```
with-rvm bin/rspec spec/domains/assistant/session_orchestrator_spec.rb
```

Expected: existing examples still pass AND new `start_from_queue!` examples pass.

If `Commerce::Order#created_by` association is via a different name (e.g. `event:` polymorphic), adapt. The test asserts `order.created_by == queued_event`.

- [ ] **Step 6: Rubocop**

```
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/session_orchestrator.rb \
  spec/domains/assistant/session_orchestrator_spec.rb
```

- [ ] **Step 7: Stage**

```
git add app/domains/assistant/services/assistant/session_orchestrator.rb \
        spec/domains/assistant/session_orchestrator_spec.rb
```

Suggested commit: `✨ SessionOrchestrator.start_from_queue! (in-place :upcoming → :in_session promotion)`

---

## Task 3: `Assistant::Tools::StartQueuedSession` (write tool)

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/start_queued_session.rb`
- Create: `spec/domains/assistant/tools/start_queued_session_spec.rb`
- Modify: `app/domains/assistant/services/assistant/tool_registry.rb`
- Modify: `spec/domains/assistant/tool_registry_spec.rb`

Additive: 12 tools temporarily (start_walk_in still registered). Suite stays green.

- [ ] **Step 1: Write the failing tool spec**

Create `spec/domains/assistant/tools/start_queued_session_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::StartQueuedSession do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
  end

  describe "#execute" do
    let!(:customer) { create(:customer_record, name: "John Smith") }
    let!(:alice)    { create(:provider_profile, name: "Alice Cruz") }
    let!(:bob)      { create(:provider_profile, name: "Bob Tan") }
    let!(:haircut)  { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:queued_event) do
      event = Calendar::Event.new(customer: customer, owner: Organization.current,
                                   starts_at: Time.current)
      event.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
      event.save!(context: :queue)
      event
    end

    it "promotes the queued event to :in_session" do
      described_class.new.execute(event_id: queued_event.id, provider_id: alice.id,
                                   service_codes: ["HAIRCUT"])
      expect(queued_event.reload.status.to_s).to eq("in_session")
    end

    it "preserves the event id (in-place update)" do
      original_id = queued_event.id
      result = described_class.new.execute(event_id: queued_event.id, provider_id: alice.id,
                                            service_codes: ["HAIRCUT"])
      expect(result[:event_id]).to eq(original_id)
    end

    it "returns event_code, order_code, summary" do
      result = described_class.new.execute(event_id: queued_event.id, provider_id: alice.id,
                                            service_codes: ["HAIRCUT"])
      expect(result[:event_code]).to be_present
      expect(result[:order_code]).to be_present
      expect(result[:summary]).to match(/Session.*started/i)
    end

    it "returns not_queued when event is already in_session" do
      queued_event.update!(status: :in_session, owner: bob)
      result = described_class.new.execute(event_id: queued_event.id, provider_id: alice.id,
                                            service_codes: ["HAIRCUT"])
      expect(result).to include(error: "not_queued", current_status: "in_session")
    end

    it "returns not_found when event_id is invalid" do
      result = described_class.new.execute(event_id: 0, provider_id: alice.id,
                                            service_codes: ["HAIRCUT"])
      expect(result).to include(error: "not_found")
    end

    it "returns provider_not_found when provider_id is invalid" do
      result = described_class.new.execute(event_id: queued_event.id, provider_id: 0,
                                            service_codes: ["HAIRCUT"])
      expect(result).to include(error: "provider_not_found")
    end

    it "returns service_unavailable for an unknown service code" do
      result = described_class.new.execute(event_id: queued_event.id, provider_id: alice.id,
                                            service_codes: ["NOSUCH"])
      expect(result).to include(error: "service_unavailable")
      expect(result[:codes]).to include("NOSUCH")
    end

    it "returns provider_busy when provider has another in_session event" do
      other_customer = create(:customer_record, name: "Maria Other")
      Calendar::Event.enqueue_and_start!(customer: other_customer, provider: alice,
                                          title: Customer.t(:appointment, name: other_customer.full_name))
      result = described_class.new.execute(event_id: queued_event.id, provider_id: alice.id,
                                            service_codes: ["HAIRCUT"])
      expect(result).to include(error: "provider_busy")
    end
  end
end
```

- [ ] **Step 2: Run, expect failure**

```
with-rvm bin/rspec spec/domains/assistant/tools/start_queued_session_spec.rb
```

Expected: FAIL with `uninitialized constant Assistant::Tools::StartQueuedSession`.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/start_queued_session.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class StartQueuedSession < RubyLLM::Tool
      description "Promote a queued (:upcoming) Calendar::Event to :in_session. " \
                  "Use after queue_customer when the chosen provider is available. " \
                  "Returns event_code, order_code, summary."

      param :event_id,      type: :integer, required: true,
                            desc: "id of the :upcoming Calendar::Event to promote"
      param :provider_id,   type: :integer, required: true,
                            desc: "provider who will serve this session (may differ from queue's original owner)"
      param :service_codes, type: :array,   required: true,
                            desc: "service codes (≥1)"

      def self.read?  = false
      def self.write? = true

      def execute(event_id:, provider_id:, service_codes:)
        event = Calendar::Event.find_by(id: event_id)
        return { error: "not_found" } unless event
        unless event.status.to_s == "upcoming"
          return { error: "not_queued", current_status: event.status.to_s }
        end

        provider = Provider::Profile.find_by(id: provider_id)
        return { error: "provider_not_found" } unless provider

        services = Catalog::Service.where(code: service_codes)
        missing  = service_codes - services.pluck(:code)
        return { error: "service_unavailable", codes: missing } if missing.any?

        if (busy = busy_event_for(provider, exclude: event))
          return { error: "provider_busy", current_event_code: busy.hashid }
        end

        result = Assistant::SessionOrchestrator.start_from_queue!(
          event: event, provider: provider, services: services.to_a
        )

        {
          event_id:   result[:event].id,
          event_code: result[:event].hashid,
          order_code: result[:order].hashid,
          summary:    "Session #{result[:event].hashid} started: " \
                      "#{event.customer.full_name} with #{provider.full_name} " \
                      "(#{services.map(&:name).join(', ')})"
        }
      end

      private

      def busy_event_for(provider, exclude:)
        Calendar::Event.status_in_session
                       .where(owner_type: "Provider::Profile", owner_id: provider.id)
                       .where.not(id: exclude.id)
                       .first
      end
    end
  end
end
```

- [ ] **Step 4: Run tool spec, expect green**

```
with-rvm bin/rspec spec/domains/assistant/tools/start_queued_session_spec.rb
```

Expected: 10 examples PASS.

- [ ] **Step 5: Update ToolRegistry spec — count 11 → 12 temporarily**

In `spec/domains/assistant/tool_registry_spec.rb`, update the existing `:session_ops + :open`, `:multi`, and (carefully) the size assertion:

```ruby
context "category :session_ops, gate :open" do
  it "returns 10 session_ops tools (start_queued_session added; start_walk_in_session still present)" do
    tools = described_class.for(category: :session_ops, gate: :open)
    expect(tools).to contain_exactly(
      Assistant::Tools::FindCustomer,
      Assistant::Tools::FindProvider,
      Assistant::Tools::FindService,
      Assistant::Tools::ListQueue,
      Assistant::Tools::ListAvailableProviders,
      Assistant::Tools::FindActiveSession,
      Assistant::Tools::QueueCustomer,
      Assistant::Tools::StartWalkInSession,
      Assistant::Tools::StartQueuedSession,
      Assistant::Tools::FinishSession
    )
  end
end

context "category :multi, gate :open" do
  it "returns all 12 tools (temporarily; start_walk_in_session removed in later task)" do
    tools = described_class.for(category: :multi, gate: :open)
    expect(tools.size).to eq(12)
  end
end
```

The `:closed` tools list is unchanged (start_queued_session is a write tool, gated out).

- [ ] **Step 6: Run registry spec, expect 2 failures**

```
with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb
```

Expected: 2 failures on the changed examples.

- [ ] **Step 7: Update ToolRegistry**

In `app/domains/assistant/services/assistant/tool_registry.rb`, update CATEGORY_TOOLS and TOOL_CLASSES — add `start_queued_session` alongside `start_walk_in_session`:

```ruby
CATEGORY_TOOLS = {
  customer_ops: %i[find_customer create_customer update_customer],
  session_ops:  %i[find_customer find_provider find_service list_queue
                   list_available_providers find_active_session
                   queue_customer start_walk_in_session start_queued_session finish_session],
  multi:        %i[find_customer create_customer update_customer
                   find_provider find_service list_queue list_available_providers
                   find_active_session
                   queue_customer start_walk_in_session start_queued_session finish_session],
  out_of_scope: []
}.freeze

TOOL_CLASSES = {
  find_customer:            Assistant::Tools::FindCustomer,
  create_customer:          Assistant::Tools::CreateCustomer,
  update_customer:          Assistant::Tools::UpdateCustomer,
  find_provider:            Assistant::Tools::FindProvider,
  find_service:             Assistant::Tools::FindService,
  list_queue:               Assistant::Tools::ListQueue,
  list_available_providers: Assistant::Tools::ListAvailableProviders,
  find_active_session:      Assistant::Tools::FindActiveSession,
  queue_customer:           Assistant::Tools::QueueCustomer,
  start_walk_in_session:    Assistant::Tools::StartWalkInSession,
  start_queued_session:     Assistant::Tools::StartQueuedSession,
  finish_session:           Assistant::Tools::FinishSession
}.freeze
```

- [ ] **Step 8: Run registry spec green**

```
with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb
```

Expected: all PASS.

- [ ] **Step 9: Full assistant suite sanity**

```
with-rvm bin/rspec spec/domains/assistant/
```

Expected: green (existing 2 pending, no new failures).

- [ ] **Step 10: Rubocop**

```
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/tools/start_queued_session.rb \
  app/domains/assistant/services/assistant/tool_registry.rb \
  spec/domains/assistant/tools/start_queued_session_spec.rb \
  spec/domains/assistant/tool_registry_spec.rb
```

- [ ] **Step 11: Stage**

```
git add app/domains/assistant/services/assistant/tools/start_queued_session.rb \
        spec/domains/assistant/tools/start_queued_session_spec.rb \
        app/domains/assistant/services/assistant/tool_registry.rb \
        spec/domains/assistant/tool_registry_spec.rb
```

Suggested commit: `✨ Tools::StartQueuedSession (in-place promote :upcoming → :in_session)`

---

## Task 4: Update `BASE_PROMPT` + re-record affected cassettes

**Files:**
- Modify: `app/domains/assistant/services/assistant/prompt_builder.rb`
- Modify: `spec/domains/assistant/prompt_builder_spec.rb`
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb` (drop find_by stub on finish session; flip start_queued_session pending → it)
- Modify: 3 cassettes under `spec/cassettes/features/assistant/`

API keys required: `MISTRAL_API_KEY` and `DEEPSEEK_API_KEY`. STOP and report NEEDS_CONTEXT if missing.

- [ ] **Step 1: Update `prompt_builder_spec.rb` assertions**

In `spec/domains/assistant/prompt_builder_spec.rb`, REPLACE the existing walk-in-flow assertions (added 2026-05-21) with these:

```ruby
describe "BASE_PROMPT session lifecycle guidance" do
  it "describes the two-step queue+start chain" do
    expect(described_class::BASE_PROMPT).to match(/queue_customer/i)
    expect(described_class::BASE_PROMPT).to match(/start_queued_session/i)
  end

  it "does NOT reference the removed start_walk_in_session tool" do
    expect(described_class::BASE_PROMPT).not_to match(/start_walk_in_session/i)
  end

  it "instructs to use find_active_session before finish" do
    expect(described_class::BASE_PROMPT).to match(/find_active_session/i)
  end

  it "still describes the busy-provider numbered options" do
    expect(described_class::BASE_PROMPT).to match(/\(1\) Queue/)
    expect(described_class::BASE_PROMPT).to match(/\(3\) Cancel/)
  end

  it "still describes currently_busy check" do
    expect(described_class::BASE_PROMPT).to match(/currently_busy/)
  end
end
```

The other existing `BASE_PROMPT` examples (rules, frozen, no organization/date, etc.) keep their assertions intact.

- [ ] **Step 2: Run prompt_builder spec, expect failures**

```
with-rvm bin/rspec spec/domains/assistant/prompt_builder_spec.rb
```

Expected: 5 failures (new lifecycle assertions; the old walk-in-flow assertions previously asserted things like `start_walk_in_session` indirectly via the existing structure).

- [ ] **Step 3: Rewrite the Walk-in flow section of `BASE_PROMPT`**

In `app/domains/assistant/services/assistant/prompt_builder.rb`, REPLACE the current Walk-in flow section (added 2026-05-21) with the new Session lifecycle section. Keep the preceding Rules block unchanged:

```ruby
BASE_PROMPT = <<~PROMPT
  You are the Care Connect staff assistant. You help staff manage customers,
  providers, and walk-in sessions in a salon/barbershop/spa.

  Rules:
  - Use the conversation history to remember IDs, codes, and prior context.
  - For WRITE actions: always summarize what you'll do and ask the user to
    confirm with "yes" before calling the tool. Never write without confirm.
  - READ tools (find_*, list_*) can be called freely without confirmation.
  - If the request is out of scope (deletion, payment capture, exports,
    refunds), refuse politely and explain what you CAN help with.
  - Be concise. Use customer/provider codes (C-XYZ, P-ABC) in replies.

  Session lifecycle:
  - Sessions always flow through queue first. There is NO single "start
    walk-in" tool. To start a session, ALWAYS chain two write tools after
    confirmation, in this exact order:
      1. queue_customer(customer_id, provider_id, service_codes)
         → returns event_id of the new :upcoming event
      2. start_queued_session(event_id, provider_id, service_codes)
         → promotes that event to :in_session, creates the order
    Emit BOTH tool_use blocks in the same response. start_queued_session
    takes the event_id from queue_customer's return value.

  - When staff requests a session start ("walk-in John with Alice", "start
    session for John with Alice"):
    * Always look up the customer (find_customer or create_customer) and
      provider (find_provider). Check the provider's currently_busy flag.
    * If provider is NOT currently_busy: propose the queue+start chain.
      Ask "Confirm? (yes/no)".
    * If provider IS currently_busy: present numbered options. Use exactly
      this format (no markdown bold, no asterisks):
        (1) Queue <customer> for <provider>
        (2) Queue <customer> (any provider)
        (3) Cancel
      On "1": call queue_customer with provider_id set (do NOT chain
      start_queued_session — provider is busy).
      On "2": call queue_customer with no provider_id.
      On "3": reply "Cancelled." and do nothing.

  - When the customer is ALREADY queued and a provider becomes free
    ("start John's session with Alice now"), skip queue_customer. Look up
    John's existing queue event via list_queue and call start_queued_session
    directly with that event_id and the now-available provider.

  - To finish a session: first call find_active_session(customer_id) to get
    the event_id. Then propose finish_session and ask for confirmation.

  - If staff asks to queue with no session start intent ("queue John"),
    call only queue_customer (single write tool, ask for confirm).
PROMPT
```

- [ ] **Step 4: Run prompt_builder spec green**

```
with-rvm bin/rspec spec/domains/assistant/prompt_builder_spec.rb
```

Expected: all PASS.

- [ ] **Step 5: Drop the Calendar::Event.find_by stub from the existing finish-session e2e**

Open `spec/domains/assistant/orchestrator_flows_spec.rb`. In the "Finish in-session customer end-to-end" describe block, REMOVE this stub:

```ruby
allow(Calendar::Event).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:id].present? ? session[:event] : orig.call(**args)
end
```

The Customer::Record.find_by stub at the top of that block STAYS (still needed for the LLM's customer lookup ID drift). The LLM now uses `find_active_session` to get a real event_id; no Calendar::Event stub needed.

- [ ] **Step 6: Flip the start_queued_session example from pending → it**

In the same file, find the "Start a queued customer's session end-to-end" describe block. Remove the `pending(...)` call and update the assertion to use the new tool path (the cassette will capture this):

```ruby
it "promotes the queued customer to an in-session walk-in",
   vcr: { cassette_name: "features/assistant/v3_start_queued_session",
          match_requests_on: %i[method uri] } do
  allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
    args[:id].present? ? john : orig.call(**args)
  end
  allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
    args[:id].present? ? alice : orig.call(**args)
  end
  allow(Calendar::Event).to receive(:find_by).and_wrap_original do |orig, **args|
    args[:id].present? ? queued_event : orig.call(**args)
  end

  Assistant::Orchestrator.call(chat: chat, message: "start session for John with Alice for haircut")
  expect(chat.reload.assistant_messages.where(role: "assistant").last.content).to match(/confirm/i)
  expect(Assistant::SessionStore.pending?(chat.reload)).to be true

  expect {
    Assistant::Orchestrator.call(chat: chat, message: "yes")
  }.to change(Calendar::Event.status_in_session, :count).by(1)
   .and change(Commerce::Order, :count).by(1)

  expect(Assistant::SessionStore.pending?(chat.reload)).to be false
end
```

The previous block's `pending(...)` comment is deleted. The new `Calendar::Event.find_by` stub is needed here (the LLM emits the recorded event_id; we map it back to the test's queued_event).

- [ ] **Step 7: Re-record `v3_walk_in.yml` (fresh chain)**

Delete the old cassette first so VCR records cleanly:

```
rm spec/cassettes/features/assistant/v3_walk_in.yml
DEEPSEEK_API_KEY=<key> MISTRAL_API_KEY=<key> RERECORD_CASSETTES=1 \
  with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "starts a walk-in session in two turns"
```

Expected: PASS. New cassette captures the queue+start chain on turn 2.

If DeepSeek emits only queue_customer (waits for separate confirmation before start_queued_session), tighten BASE_PROMPT: re-emphasize "BOTH tool_use blocks in the SAME response." Re-record.

The existing test assertion (`.change(Calendar::Event, :count).by(1).and change(Commerce::Order, :count).by(1)`) still holds because the chain still creates 1 event + 1 order net.

- [ ] **Step 8: Re-record `v3_start_queued_session.yml`**

Delete and re-record:

```
rm spec/cassettes/features/assistant/v3_start_queued_session.yml
DEEPSEEK_API_KEY=<key> MISTRAL_API_KEY=<key> RERECORD_CASSETTES=1 \
  with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "promotes the queued customer"
```

Expected: PASS. Captures the LLM calling start_queued_session directly on the existing queued event.

- [ ] **Step 9: Re-record `v3_finish_session.yml`**

Delete and re-record:

```
rm spec/cassettes/features/assistant/v3_finish_session.yml
DEEPSEEK_API_KEY=<key> MISTRAL_API_KEY=<key> RERECORD_CASSETTES=1 \
  with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "finishes John's session"
```

Expected: PASS. Captures LLM calling find_active_session before finish_session.

If the LLM still tries to call finish_session directly without find_active_session, tighten BASE_PROMPT's "To finish a session" rule. Re-record.

- [ ] **Step 10: Replay full feature spec**

```
with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: ALL 5 examples PASS (4 previously green + 1 previously pending now green = 5; the find_active_session example is added in Task 6).

- [ ] **Step 11: Full suite sanity**

```
with-rvm bin/rspec spec/domains/assistant/
```

Expected: green (1 pending: the leak watchdog; Test B no longer pending — that's progress).

- [ ] **Step 12: Rubocop**

```
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/prompt_builder.rb \
  spec/domains/assistant/prompt_builder_spec.rb \
  spec/domains/assistant/orchestrator_flows_spec.rb
```

- [ ] **Step 13: Stage**

```
git add app/domains/assistant/services/assistant/prompt_builder.rb \
        spec/domains/assistant/prompt_builder_spec.rb \
        spec/domains/assistant/orchestrator_flows_spec.rb \
        spec/cassettes/features/assistant/v3_walk_in.yml \
        spec/cassettes/features/assistant/v3_start_queued_session.yml \
        spec/cassettes/features/assistant/v3_finish_session.yml
```

Suggested commit: `📝 BASE_PROMPT: session lifecycle + re-record 3 cassettes for queue+start chain`

---

## Task 5: Remove `StartWalkInSession` + `SessionOrchestrator.start!`

**Files:**
- Delete: `app/domains/assistant/services/assistant/tools/start_walk_in_session.rb`
- Delete: `spec/domains/assistant/tools/start_walk_in_session_spec.rb`
- Modify: `app/domains/assistant/services/assistant/session_orchestrator.rb` (delete `start!` method)
- Modify: `app/domains/assistant/services/assistant/tool_registry.rb` (remove `start_walk_in_session`)
- Modify: `spec/domains/assistant/tool_registry_spec.rb` (update counts)
- Modify: `spec/domains/assistant/session_orchestrator_spec.rb` (remove `.start!` example if present)

- [ ] **Step 1: Verify no surviving callers**

```
grep -rn "start_walk_in_session\|SessionOrchestrator\.start!" \
  app/ spec/ config/ | grep -v "session_orchestrator\.rb"
```

Expected: nothing (or only doc comments). If anything in `app/` or `spec/` outside `session_orchestrator.rb` still references these, STOP and resolve before deletion.

- [ ] **Step 2: Update ToolRegistry spec assertions (down to 11)**

In `spec/domains/assistant/tool_registry_spec.rb`, restore counts to 11:

```ruby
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

context "category :multi, gate :open" do
  it "returns all 11 tools" do
    tools = described_class.for(category: :multi, gate: :open)
    expect(tools.size).to eq(11)
  end
end
```

- [ ] **Step 3: Run spec, expect failures**

```
with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb
```

Expected: 2 failures (still has start_walk_in_session in registry).

- [ ] **Step 4: Remove `start_walk_in_session` from ToolRegistry**

Edit `app/domains/assistant/services/assistant/tool_registry.rb`. Remove `start_walk_in_session` from both `:session_ops` and `:multi` lists, and from `TOOL_CLASSES`:

```ruby
CATEGORY_TOOLS = {
  customer_ops: %i[find_customer create_customer update_customer],
  session_ops:  %i[find_customer find_provider find_service list_queue
                   list_available_providers find_active_session
                   queue_customer start_queued_session finish_session],
  multi:        %i[find_customer create_customer update_customer
                   find_provider find_service list_queue list_available_providers
                   find_active_session
                   queue_customer start_queued_session finish_session],
  out_of_scope: []
}.freeze

TOOL_CLASSES = {
  find_customer:            Assistant::Tools::FindCustomer,
  create_customer:          Assistant::Tools::CreateCustomer,
  update_customer:          Assistant::Tools::UpdateCustomer,
  find_provider:            Assistant::Tools::FindProvider,
  find_service:             Assistant::Tools::FindService,
  list_queue:               Assistant::Tools::ListQueue,
  list_available_providers: Assistant::Tools::ListAvailableProviders,
  find_active_session:      Assistant::Tools::FindActiveSession,
  queue_customer:           Assistant::Tools::QueueCustomer,
  start_queued_session:     Assistant::Tools::StartQueuedSession,
  finish_session:           Assistant::Tools::FinishSession
}.freeze
```

- [ ] **Step 5: Delete the tool file + its spec**

```
rm app/domains/assistant/services/assistant/tools/start_walk_in_session.rb
rm spec/domains/assistant/tools/start_walk_in_session_spec.rb
```

- [ ] **Step 6: Remove `SessionOrchestrator.start!` method**

Open `app/domains/assistant/services/assistant/session_orchestrator.rb`. Delete the `start!` method entirely. Keep `start_from_queue!` and `finish!`.

If `start!` extracted helper methods (`build_order_for`, etc.) that are now used by `start_from_queue!` as well, keep those helpers. Only the public `start!` method body goes.

If `start!`'s helpers had `private_class_method` declarations, leave them — they're still referenced.

- [ ] **Step 7: Remove obsolete `.start!` examples from session_orchestrator_spec**

In `spec/domains/assistant/session_orchestrator_spec.rb`, find any `describe ".start!"` blocks (from the original v3 work). Delete them. Keep the new `describe ".start_from_queue!"` and any `describe ".finish!"` blocks.

- [ ] **Step 8: Run all the touched specs**

```
with-rvm bin/rspec \
  spec/domains/assistant/session_orchestrator_spec.rb \
  spec/domains/assistant/tool_registry_spec.rb
```

Expected: all PASS.

- [ ] **Step 9: Full suite gate**

```
with-rvm bin/rspec spec/domains/assistant/
```

Expected: green (1 pending: the leak watchdog only — start_queued_session example is no longer pending after Task 4).

If anything red, you're likely missing a callsite — re-run the grep from Step 1.

- [ ] **Step 10: Rubocop**

```
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/session_orchestrator.rb \
  app/domains/assistant/services/assistant/tool_registry.rb \
  spec/domains/assistant/session_orchestrator_spec.rb \
  spec/domains/assistant/tool_registry_spec.rb
```

- [ ] **Step 11: Stage**

```
git add -A app/domains/assistant/services/assistant/tools/
git add -A spec/domains/assistant/tools/
git add app/domains/assistant/services/assistant/session_orchestrator.rb \
        spec/domains/assistant/session_orchestrator_spec.rb \
        app/domains/assistant/services/assistant/tool_registry.rb \
        spec/domains/assistant/tool_registry_spec.rb
```

Suggested commit: `🔥 Remove start_walk_in_session tool + SessionOrchestrator.start! (replaced by queue+start chain)`

---

## Task 6: Add `find_active_session` e2e test

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`
- Create: `spec/cassettes/features/assistant/v3_find_active_session.yml`

API keys required.

- [ ] **Step 1: Append the new e2e example**

In `spec/domains/assistant/orchestrator_flows_spec.rb`, add a new describe block AFTER the existing five:

```ruby
describe "Find active session end-to-end" do
  let!(:john)    { create(:customer_record, name: "John Active") }
  let!(:alice)   { create(:provider_profile, name: "Alice Cruz") }
  let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
  let!(:session) do
    queued = Calendar::Event.new(customer: john, owner: Organization.current,
                                  starts_at: Time.current)
    queued.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
    queued.save!(context: :queue)
    Assistant::SessionOrchestrator.start_from_queue!(
      event: queued, provider: alice, services: [haircut]
    )
  end

  it "looks up John's active session via find_active_session",
     vcr: { cassette_name: "features/assistant/v3_find_active_session",
            match_requests_on: %i[method uri] } do
    allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
      args[:id].present? ? john : orig.call(**args)
    end

    Assistant::Orchestrator.call(chat: chat, message: "is John still in session?")
    last = chat.reload.assistant_messages.where(role: "assistant").last.content
    expect(last).to match(/Alice/i)
    expect(last).to match(/in[\s-]?session|active|session/i)
  end
end
```

- [ ] **Step 2: Record the cassette**

```
DEEPSEEK_API_KEY=<key> MISTRAL_API_KEY=<key> RERECORD_CASSETTES=1 \
  with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Find active session"
```

Expected: PASS. New cassette `v3_find_active_session.yml`.

If the LLM doesn't call find_active_session at all (just guesses from chat history), tighten BASE_PROMPT's "to finish a session" rule and re-record. Or if the LLM gives a verbose answer that doesn't trip the regex assertions, loosen the assertions (e.g. just check `last.match?(/Alice/i)`).

- [ ] **Step 3: Replay**

```
with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: 6 examples PASS, 0 pending.

- [ ] **Step 4: Final full-suite gate**

```
with-rvm bin/rspec spec/domains/assistant/
```

Expected: ~180+ examples, 0 failures, 1 pending (leak watchdog only).

- [ ] **Step 5: Rubocop**

```
with-rvm bin/rubocop spec/domains/assistant/orchestrator_flows_spec.rb
```

- [ ] **Step 6: Stage**

```
git add spec/domains/assistant/orchestrator_flows_spec.rb \
        spec/cassettes/features/assistant/v3_find_active_session.yml
```

Suggested commit: `✅ e2e: find_active_session lookup ("is John still in session?")`

---

## Task 7: Documentation updates

**Files:**
- Modify: `app/domains/assistant/ARCHITECTURE.md`
- Modify: `CLAUDE.md` (AI Agents section)
- Modify: `docs/adr/0014-llm-orchestrator-architecture.md` (Notable findings appendix)

No code changes. No suite impact.

- [ ] **Step 1: Update `app/domains/assistant/ARCHITECTURE.md`**

Find the "Tool inventory" section. Update the tool list:

```markdown
**Reads (always available within category):**
- `find_customer`, `find_provider`, `find_service`, `list_queue`,
  `list_available_providers`, `find_active_session`

**Writes (only when `ConfirmGate` is `:open`):**
- `create_customer`, `update_customer`, `queue_customer`,
  `start_queued_session`, `finish_session`
```

(Note: `start_walk_in_session` removed; `start_queued_session` and `find_active_session` added.)

Find the LLM providers / lifecycle section if it exists; add a brief lifecycle note:

```markdown
## Session lifecycle

Sessions always flow through queue first:

```
   (none) ──queue_customer──> :upcoming ──start_queued_session──> :in_session ──finish_session──> :occured
```

No "create a fresh in-session" path. The LLM composes `queue_customer` →
`start_queued_session` as two tool_use blocks in one confirmed turn for
walk-ins. To finish a session, `find_active_session(customer_id)` returns
the event_id needed by `finish_session`.
```

- [ ] **Step 2: Update `CLAUDE.md` AI Agents section**

Find the "AI Agents (`app/domains/assistant/services/assistant/`)" section. Update the tool count line and the tool list:

```markdown
- `Assistant::Tools::*` — 11 atomic `RubyLLM::Tool` subclasses (6 read + 5 write).
  Reads: find_customer, find_provider, find_service, list_queue,
  list_available_providers, find_active_session. Writes: create_customer,
  update_customer, queue_customer, start_queued_session, finish_session.
  Sessions flow through queue first — no direct walk-in tool; the LLM
  composes queue_customer → start_queued_session in one confirmed turn.
```

- [ ] **Step 3: Append "Notable findings" entry to `docs/adr/0014-llm-orchestrator-architecture.md`**

After the existing "Notable findings during implementation" bullets, add:

```markdown
- **Lifecycle completion (2026-05-21):** Two lifecycle gaps surfaced after
  the initial v3 ship — queued customers couldn't be promoted to in_session
  (verify_customer_uniqueness rejected start_walk_in_session's fresh-event
  approach), and finish_session was unreachable because no read tool
  exposed the in-session event_id. Resolved by removing start_walk_in_session
  + SessionOrchestrator.start! entirely; sessions now always flow through
  :upcoming → :in_session → :occured via composition of queue_customer →
  start_queued_session → finish_session. Added find_active_session(customer_id)
  for the finish lookup. Net tool count 10 → 11. See
  docs/superpowers/specs/2026-05-21-v3-lifecycle-completion-design.md.
```

- [ ] **Step 4: Quick suite sanity (no code changes, but verify)**

```
with-rvm bin/rspec spec/domains/assistant/
```

Expected: green (no changes from Task 6 except docs).

- [ ] **Step 5: Stage**

```
git add app/domains/assistant/ARCHITECTURE.md \
        CLAUDE.md \
        docs/adr/0014-llm-orchestrator-architecture.md
```

Suggested commit: `📝 Docs: v3 lifecycle completion (ARCHITECTURE, CLAUDE.md, ADR 0014 appendix)`

---

## Final acceptance criteria

- [ ] `with-rvm bin/rspec spec/domains/assistant/` — all green, 1 pending (leak watchdog only — the Test B pending is now `it`)
- [ ] `with-rvm bin/rubocop app/domains/assistant/services/assistant/` — clean
- [ ] `Assistant::Tools::FindActiveSession` exists, registered in `:session_ops` + `:multi` as a read tool
- [ ] `Assistant::Tools::StartQueuedSession` exists, registered as a write tool
- [ ] `Assistant::Tools::StartWalkInSession` does NOT exist
- [ ] `Assistant::SessionOrchestrator.start!` does NOT exist; `start_from_queue!` does
- [ ] `BASE_PROMPT` contains "queue_customer" + "start_queued_session" + "find_active_session"; does NOT contain "start_walk_in_session"
- [ ] `orchestrator_flows_spec.rb` — 6 examples, all green (no pending)
- [ ] 6 cassettes in `spec/cassettes/features/assistant/`: v3_walk_in (re-recorded), v3_walk_in_busy (unchanged), v3_queue_customer (unchanged), v3_start_queued_session (re-recorded), v3_finish_session (re-recorded), v3_find_active_session (new)
- [ ] ARCHITECTURE.md + CLAUDE.md + ADR 0014 reflect the new lifecycle

---

## Notes / risks

- **LLM chain reliability** is the highest-risk part of this work. The two-tool chain (`queue_customer` → `start_queued_session`) is something DeepSeek may not emit on its first turn. Be prepared to iterate `BASE_PROMPT` 2-3 times during Task 4's cassette recording. The walk-in-rule spec's existing two-step `(1)/(2)/(3)` pattern provides precedent that DeepSeek CAN chain two writes in one turn — but the prompt has to be specific.
- **Cassette ID drift** continues to require `find_by` stubs (same pattern as the walk-in busy-fallback cassette). The implementer should re-apply that pattern as needed.
- **Migration order matters** — each task keeps the suite green at its commit boundary. Don't reorder Tasks 4 and 5 (the prompt + re-record must happen before the tool removal, or the existing walk-in cassette will break in the gap).
- **`SessionOrchestrator.start!` deletion** is irreversible from this branch. If any unknown caller exists outside the `assistant` domain (a controller, a job, a mailer that calls it directly), Step 1 of Task 5 surfaces it.
- **Doc updates in Task 7** are minimal but worth doing in the same branch so v3's architecture story stays consistent. They're the smallest, lowest-risk task — could be done first or last.
