# Code-Based Tool Params Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace integer ID params (`customer_id`, `provider_id`, `event_id`) in all v3 write tools with string code params (`customer_code`, `provider_code`, `event_code`) so the LLM pipeline never handles raw integers.

**Architecture:** Each tool's param names and internal AR lookups change — `find_by(id:)` → `find_by(code:)` for customer/provider, `find_by_hashid` for calendar events. The `queue_customer` return value also changes: `event_id: event.id` → `event_code: event.hashid`. The DispatchAgent and ActorAgent prompts are updated to reference the new param names and event code prefix (`Q`). VCR cassette stubs in the orchestrator flow spec are updated to intercept the new lookup calls.

**Tech Stack:** Ruby on Rails, RubyLLM::Tool, CodeHashids concern (Customer/Provider), hashid-rails gem (Calendar::Event / Commerce::Order), RSpec, VCR

---

## File Map

**Modified tool files:**
- `app/domains/assistant/services/assistant/tools/queue_customer.rb` — param rename + lookup + return value
- `app/domains/assistant/services/assistant/tools/start_queued_session.rb` — param rename + lookup
- `app/domains/assistant/services/assistant/tools/finish_session.rb` — param rename + lookup
- `app/domains/assistant/services/assistant/tools/update_customer.rb` — param rename + lookup
- `app/domains/assistant/services/assistant/tools/find_active_session.rb` — param rename + lookup + drop `event_id` from return

**Modified prompt files:**
- `app/domains/assistant/services/assistant/dispatch_agent.rb` — update code identification, session start rules, examples
- `app/domains/assistant/services/assistant/actor_agent.rb` — update procedure guides

**Modified spec files:**
- `spec/domains/assistant/tools/queue_customer_spec.rb`
- `spec/domains/assistant/tools/start_queued_session_spec.rb`
- `spec/domains/assistant/tools/finish_session_spec.rb`
- `spec/domains/assistant/tools/update_customer_spec.rb`
- `spec/domains/assistant/tools/find_active_session_spec.rb`
- `spec/domains/assistant/orchestrator_flows_spec.rb` — update stubs + re-record cassettes

---

## Background: Code systems

| Entity | Model | Code prefix | Lookup method |
|---|---|---|---|
| Customer | `Customer::Record` | `C` (e.g. `CABC1`) | `find_by(code:)` |
| Provider | `Provider::Profile` | `P` (e.g. `PABC1`) | `find_by(code:)` |
| Calendar::Event | `Calendar::Event` | `Q` (e.g. `Qabc123`) | `find_by_hashid` |
| Commerce::Order | `Commerce::Order` | `O` (e.g. `Oabc123`) | `find_by_hashid` |
| Catalog::Service | `Catalog::Service` | `SVC-` (e.g. `SVC-HRCT`) | `where(code:)` (unchanged) |
| Catalog::Product | `Catalog::Product` | `PRD-` (e.g. `PRD-GEL`) | `where(code:)` (unchanged) |

`find_by_hashid` (from hashid-rails) can return an empty Array (undecodable input) or raise `ActiveRecord::RecordNotFound` (valid hash, no DB row). Always guard with the defensive helper pattern from `add_item_to_order.rb`.

---

## Task 1: Update `queue_customer` tool + spec

**Files:**
- Modify: `app/domains/assistant/services/assistant/tools/queue_customer.rb`
- Modify: `spec/domains/assistant/tools/queue_customer_spec.rb`

- [ ] **Step 1: Update the spec to use codes**

Replace every `customer_id:` and `provider_id:` call with `customer_code:` and `provider_code:`. Also assert `event_code` in the return value instead of `event_id`.

Full replacement for `spec/domains/assistant/tools/queue_customer_spec.rb`:

```ruby
require "rails_helper"

RSpec.describe Assistant::Tools::QueueCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    let!(:carl) { create(:customer_record, name: "Carl Queue") }

    it "creates an upcoming Calendar::Event for the customer" do
      expect do
        described_class.new.execute(customer_code: carl.code)
      end.to change(Calendar::Event, :count).by(1)

      created = Calendar::Event.order(:created_at).last
      expect(created.customer).to eq(carl)
      expect(created.status.to_s).to eq("upcoming")
    end

    it "returns event_code, customer_code, queue_position, summary" do
      result = described_class.new.execute(customer_code: carl.code)
      expect(result[:event_code]).to be_present
      expect(result[:customer_code]).to eq(carl.code)
      expect(result[:queue_position]).to be_a(Integer)
      expect(result[:queue_position]).to be >= 1
      expect(result[:summary]).to match(/Carl Queue/)
    end

    it "returns already_queued when the customer is already in queue" do
      described_class.new.execute(customer_code: carl.code)
      result = described_class.new.execute(customer_code: carl.code)
      expect(result).to include(error: "already_queued")
      expect(result[:queue_position]).to be_a(Integer)
    end

    it "returns not_found for unknown customer_code" do
      result = described_class.new.execute(customer_code: "CZZZZZ")
      expect(result).to include(error: "not_found")
    end

    context "with provider_code" do
      let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

      it "queues the customer with the provider as owner" do
        described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
        expect(Calendar::Event.order(:created_at).last.owner).to eq(alice)
      end

      it "returns the provider_code in the payload" do
        result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
        expect(result[:provider_code]).to eq(alice.code)
      end

      it "returns provider_not_found when provider_code is invalid" do
        result = described_class.new.execute(customer_code: carl.code, provider_code: "PZZZZZ")
        expect(result).to include(error: "provider_not_found")
      end

      it "blocks duplicate queueing under the SAME provider" do
        described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
        result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
        expect(result).to include(error: "already_queued")
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec to confirm it fails**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/queue_customer_spec.rb
```

Expected: failures mentioning unknown keyword `customer_code`.

- [ ] **Step 3: Update the tool implementation**

Full replacement for `app/domains/assistant/services/assistant/tools/queue_customer.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class QueueCustomer < RubyLLM::Tool
      description "Add a customer to the waiting queue. If provider_code is given, " \
                  "queue under that provider's line; otherwise queue in the generic line."
      param :customer_code, type: :string, required: true, desc: "Customer code (e.g. C-ABC1)"
      param :provider_code,
        type: :string,
        required: false,
        desc: "If provided, customer joins this provider's queue. " \
              "Omit for a generic queue entry."

      def self.read? = false

      def self.write? = true

      def execute(customer_code:, provider_code: nil)
        customer = Customer::Record.find_by(code: customer_code)
        return {error: "not_found"} unless customer

        owner = resolve_owner(provider_code)
        return {error: "provider_not_found"} if provider_code && owner.nil?

        if (existing = existing_queued_event_for(customer, owner))
          return {
            error: "already_queued",
            queue_position: position_of(existing)
          }
        end

        event = create_queue_event(customer, owner)

        {
          event_code: event.hashid,
          customer_code: customer.code,
          provider_code: provider_code ? owner.code : nil,
          queue_position: position_of(event),
          summary: "#{customer.full_name} queued at position #{position_of(event)}"
        }.compact
      end

      private

      def resolve_owner(provider_code)
        return Organization.current unless provider_code

        Provider::Profile.find_by(code: provider_code)
      end

      def existing_queued_event_for(customer, owner)
        Calendar::Event.status_upcoming
          .where(customer: customer, owner: owner)
          .order(:starts_at)
          .first
      end

      # Queue entries are owned by either a specific Provider::Profile (when
      # provider_code is given) or the current Organization for a generic queue
      # entry. Saved with context: :queue to engage queue-specific validations
      # and skip schedule-availability checks.
      def create_queue_event(customer, owner)
        event = Calendar::Event.new(
          customer: customer,
          owner: owner,
          starts_at: Time.zone.now
        )
        event.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
        event.save!(context: :queue)
        event
      end

      def position_of(event)
        Calendar::Event.status_upcoming.order(:starts_at).pluck(:id).index(event.id).to_i + 1
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to confirm it passes**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/queue_customer_spec.rb
```

Expected: all examples pass.

- [ ] **Step 5: Run rubocop on the changed files**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/assistant/tools/queue_customer.rb spec/domains/assistant/tools/queue_customer_spec.rb
```

Fix any offenses before committing.

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/tools/queue_customer.rb \
        spec/domains/assistant/tools/queue_customer_spec.rb
git commit -m "♻️ queue_customer: use customer_code/provider_code params; return event_code"
```

---

## Task 2: Update `start_queued_session` tool + spec

**Files:**
- Modify: `app/domains/assistant/services/assistant/tools/start_queued_session.rb`
- Modify: `spec/domains/assistant/tools/start_queued_session_spec.rb`

- [ ] **Step 1: Update the spec**

Full replacement for `spec/domains/assistant/tools/start_queued_session_spec.rb`:

```ruby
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
    let!(:haircut)  { create(:catalog_service, code: "SVC-HAIRCUT", name: "Haircut") }
    let!(:queued_event) do
      event = Calendar::Event.new(
        customer: customer,
        owner: Organization.current,
        starts_at: Time.current
      )
      event.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
      event.save!(context: :queue)
      event
    end

    it "promotes the queued event to :in_session" do
      described_class.new.execute(
        event_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(queued_event.reload.status.to_s).to eq("in_session")
    end

    it "returns event_code, order_code, summary" do
      result = described_class.new.execute(
        event_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result[:event_code]).to be_present
      expect(result[:order_code]).to be_present
      expect(result[:summary]).to match(/Session.*started/i)
    end

    it "does not return event_id in the payload" do
      result = described_class.new.execute(
        event_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result).not_to have_key(:event_id)
    end

    it "returns not_queued when event is already in_session" do
      queued_event.update!(status: :in_session, owner: bob)
      result = described_class.new.execute(
        event_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result).to include(error: "not_queued", current_status: "in_session")
    end

    it "returns not_found when event_code is invalid" do
      result = described_class.new.execute(
        event_code: "QINVALID",
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result).to include(error: "not_found")
    end

    it "returns provider_not_found when provider_code is invalid" do
      result = described_class.new.execute(
        event_code: queued_event.hashid,
        provider_code: "PZZZZZ",
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result).to include(error: "provider_not_found")
    end

    it "returns service_unavailable for an unknown service code" do
      result = described_class.new.execute(
        event_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-NOSUCH"]
      )
      expect(result).to include(error: "service_unavailable")
      expect(result[:codes]).to include("SVC-NOSUCH")
    end

    it "returns provider_busy when provider has another in_session event" do
      other_customer = create(:customer_record, name: "Maria Other")
      Calendar::Event.enqueue_and_start!(
        customer: other_customer,
        provider: alice,
        title: Customer.t(:appointment, name: other_customer.full_name)
      )
      result = described_class.new.execute(
        event_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result).to include(error: "provider_busy")
    end
  end
end
```

- [ ] **Step 2: Run the spec to confirm it fails**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/start_queued_session_spec.rb
```

Expected: failures mentioning unknown keyword `event_code`.

- [ ] **Step 3: Update the tool implementation**

Full replacement for `app/domains/assistant/services/assistant/tools/start_queued_session.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class StartQueuedSession < RubyLLM::Tool
      description "Promote a queued (:upcoming) Calendar::Event to :in_session. " \
                  "Use after queue_customer when the chosen provider is available. " \
                  "Returns event_code, order_code, summary."

      param :event_code,
        type: :string,
        required: true,
        desc: "code of the :upcoming Calendar::Event to promote (e.g. Qabc123)"
      param :provider_code,
        type: :string,
        required: true,
        desc: "code of the provider who will serve this session (e.g. PABC1)"
      param :service_codes,
        type: :array,
        required: true,
        desc: "service codes (>=1)"

      def self.read?  = false
      def self.write? = true

      def execute(event_code:, provider_code:, service_codes:)
        event = find_event(event_code)
        return {error: "not_found"} unless event

        unless event.status.to_s == "upcoming"
          return {error: "not_queued", current_status: event.status.to_s}
        end

        provider = Provider::Profile.find_by(code: provider_code)
        return {error: "provider_not_found"} unless provider

        services = Catalog::Service.where(code: service_codes)
        missing  = service_codes - services.pluck(:code)
        return {error: "service_unavailable", codes: missing} if missing.any?

        if (busy = busy_event_for(provider, exclude: event))
          return {error: "provider_busy", current_event_code: busy.hashid}
        end

        result = Assistant::SessionOrchestrator.start_from_queue!(
          event: event, provider: provider, services: services.to_a
        )

        {
          event_code: result[:event].hashid,
          order_code: result[:order].hashid,
          summary: "Session #{result[:event].hashid} started: " \
                   "#{event.customer.full_name} with #{provider.full_name} " \
                   "(#{services.map(&:name).join(", ")})"
        }
      end

      private

      def find_event(event_code)
        result = Calendar::Event.find_by_hashid(event_code)
        result.is_a?(Array) ? nil : result
      rescue ActiveRecord::RecordNotFound
        nil
      end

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

- [ ] **Step 4: Run the spec to confirm it passes**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/start_queued_session_spec.rb
```

Expected: all examples pass.

- [ ] **Step 5: Run rubocop**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/assistant/tools/start_queued_session.rb spec/domains/assistant/tools/start_queued_session_spec.rb
```

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/tools/start_queued_session.rb \
        spec/domains/assistant/tools/start_queued_session_spec.rb
git commit -m "♻️ start_queued_session: use event_code/provider_code params"
```

---

## Task 3: Update `finish_session` tool + spec

**Files:**
- Modify: `app/domains/assistant/services/assistant/tools/finish_session.rb`
- Modify: `spec/domains/assistant/tools/finish_session_spec.rb`

- [ ] **Step 1: Update the spec**

Full replacement for `spec/domains/assistant/tools/finish_session_spec.rb`:

```ruby
require "rails_helper"

RSpec.describe Assistant::Tools::FinishSession do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
  end

  describe "#execute" do
    let!(:customer) { create(:customer_record, name: "John Smith") }
    let!(:provider) { create(:provider_profile, name: "Alice Cruz") }
    let!(:service)  { create(:catalog_service, name: "Haircut", code: "HAIRCUT") }

    let(:session) do
      queued = Calendar::Event.new(customer: customer, owner: provider, starts_at: Time.current)
      queued.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
      queued.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued, provider: provider, services: [service]
      )
    end

    it "transitions the event to :occured" do
      event = session[:event]
      described_class.new.execute(event_code: event.hashid)
      expect(event.reload.status.to_s).to eq("occured")
    end

    it "returns event_code, order_code, summary" do
      event  = session[:event]
      result = described_class.new.execute(event_code: event.hashid)
      expect(result[:event_code]).to eq(event.hashid)
      expect(result[:summary]).to match(/finished|closed/i)
    end

    it "returns not_found for unknown event_code" do
      result = described_class.new.execute(event_code: "QINVALID")
      expect(result).to include(error: "not_found")
    end

    it "returns not_in_session when event is not in_session" do
      event = session[:event]
      event.update!(status: :upcoming)
      result = described_class.new.execute(event_code: event.hashid)
      expect(result).to include(error: "not_in_session")
      expect(result[:current_status]).to eq("upcoming")
    end
  end
end
```

- [ ] **Step 2: Run the spec to confirm it fails**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/finish_session_spec.rb
```

Expected: failures mentioning unknown keyword `event_code`.

- [ ] **Step 3: Update the tool implementation**

Full replacement for `app/domains/assistant/services/assistant/tools/finish_session.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class FinishSession < RubyLLM::Tool
      description "Mark an in-progress session as completed and close its order."
      param :event_code, type: :string, required: true, desc: "Calendar::Event code (e.g. Qabc123)"

      def self.read? = false

      def self.write? = true

      def execute(event_code:)
        event = find_event(event_code)
        return {error: "not_found"} unless event

        unless event.status.to_s == "in_session"
          return {error: "not_in_session", current_status: event.status.to_s}
        end

        result         = Assistant::SessionOrchestrator.finish!(event: event)
        finished_event = result[:event]
        finished_order = result[:order]

        {
          event_code: finished_event.hashid,
          order_code: finished_order&.hashid,
          total_cents: finished_order&.total_cents,
          summary: "Session #{finished_event.hashid} finished" \
                   "#{finished_order ? ", order #{finished_order.hashid} closed" : ""}"
        }.compact
      end

      private

      def find_event(event_code)
        result = Calendar::Event.find_by_hashid(event_code)
        result.is_a?(Array) ? nil : result
      rescue ActiveRecord::RecordNotFound
        nil
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to confirm it passes**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/finish_session_spec.rb
```

Expected: all examples pass.

- [ ] **Step 5: Run rubocop**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/assistant/tools/finish_session.rb spec/domains/assistant/tools/finish_session_spec.rb
```

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/tools/finish_session.rb \
        spec/domains/assistant/tools/finish_session_spec.rb
git commit -m "♻️ finish_session: use event_code param"
```

---

## Task 4: Update `update_customer` tool + spec

**Files:**
- Modify: `app/domains/assistant/services/assistant/tools/update_customer.rb`
- Modify: `spec/domains/assistant/tools/update_customer_spec.rb`

- [ ] **Step 1: Update the spec**

Full replacement for `spec/domains/assistant/tools/update_customer_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::UpdateCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
  end

  describe "#execute" do
    let!(:john) { create(:customer_record, name: "John Smith") }

    it "updates the full_name and returns changed_fields" do
      result = described_class.new.execute(customer_code: john.code, full_name: "John Doe")
      expect(result[:changed_fields]).to include("full_name")
      expect(john.reload.full_name).to eq("John Doe")
    end

    it "updates msisdn when phone provided" do
      described_class.new.execute(customer_code: john.code, phone: "+639179999999")
      expect(john.reload.msisdn).to eq("+639179999999")
    end

    it "updates email when email provided" do
      described_class.new.execute(customer_code: john.code, email: "jd@example.com")
      expect(john.reload.email).to eq("jd@example.com")
    end

    it "returns not_found for unknown customer_code" do
      result = described_class.new.execute(customer_code: "CZZZZZ", full_name: "anything")
      expect(result).to include(error: "not_found")
    end

    it "returns no_changes when nothing supplied" do
      result = described_class.new.execute(customer_code: john.code)
      expect(result).to include(error: "no_changes")
    end
  end
end
```

- [ ] **Step 2: Run the spec to confirm it fails**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/update_customer_spec.rb
```

Expected: failures mentioning unknown keyword `customer_code`.

- [ ] **Step 3: Update the tool implementation**

Full replacement for `app/domains/assistant/services/assistant/tools/update_customer.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class UpdateCustomer < RubyLLM::Tool
      description "Update an existing customer's fields. ALWAYS confirm with the user."
      param :customer_code,
        type: :string,
        required: true,
        desc: "Customer code (e.g. C-ABC1), typically returned from find_customer"
      param :full_name, type: :string, required: false
      param :phone, type: :string, required: false
      param :email, type: :string, required: false

      def self.read? = false

      def self.write? = true

      def execute(customer_code:, full_name: nil, phone: nil, email: nil)
        customer = Customer::Record.find_by(code: customer_code)
        return {error: "not_found"} unless customer

        changed = []
        if full_name.present? && full_name != customer.full_name
          customer.name = full_name
          changed << "full_name"
        end
        if phone.present? && phone != customer.msisdn
          customer.msisdn = phone
          changed << "phone"
        end
        if email.present? && email != customer.email
          customer.email = email
          changed << "email"
        end

        return {error: "no_changes"} if changed.empty?

        customer.save!

        {
          code: customer.code,
          changed_fields: changed,
          summary: summarize(customer, changed, phone, email)
        }
      rescue ActiveRecord::RecordInvalid => e
        {error: "invalid", message: e.message}
      end

      private

      def summarize(customer, changed, phone, email)
        bits = []
        bits << "name to #{customer.full_name}" if changed.include?("full_name")
        bits << "phone to #{phone}" if changed.include?("phone")
        bits << "email to #{email}" if changed.include?("email")
        "Updated #{customer.full_name} (#{customer.code}): #{bits.join(", ")}"
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to confirm it passes**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/update_customer_spec.rb
```

Expected: all examples pass.

- [ ] **Step 5: Run rubocop**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/assistant/tools/update_customer.rb spec/domains/assistant/tools/update_customer_spec.rb
```

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/tools/update_customer.rb \
        spec/domains/assistant/tools/update_customer_spec.rb
git commit -m "♻️ update_customer: use customer_code param"
```

---

## Task 5: Update `find_active_session` tool + spec

**Files:**
- Modify: `app/domains/assistant/services/assistant/tools/find_active_session.rb`
- Modify: `spec/domains/assistant/tools/find_active_session_spec.rb`

- [ ] **Step 1: Update the spec**

Full replacement for `spec/domains/assistant/tools/find_active_session_spec.rb`:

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
    let!(:haircut) { create(:catalog_service, code: "SVC-HAIRCUT", name: "Haircut") }

    context "with no active session" do
      it "returns no_active_session error" do
        result = described_class.new.execute(customer_code: john.code)
        expect(result).to include(error: "no_active_session")
      end
    end

    context "with customer in an active session" do
      let!(:session) do
        queued = Calendar::Event.new(customer: john, owner: alice, starts_at: Time.current)
        queued.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
        queued.save!(context: :queue)
        Assistant::SessionOrchestrator.start_from_queue!(
          event: queued, provider: alice, services: [haircut]
        )
      end

      it "returns event_code, provider info, started_at — no event_id" do
        result = described_class.new.execute(customer_code: john.code)
        expect(result[:event_code]).to eq(session[:event].hashid)
        expect(result[:provider_name]).to eq("Alice Cruz")
        expect(result[:provider_code]).to eq(alice.code)
        expect(result[:started_at]).to be_present
        expect(result).not_to have_key(:event_id)
      end

      it "does not return :error key on success" do
        result = described_class.new.execute(customer_code: john.code)
        expect(result).not_to have_key(:error)
      end
    end

    context "with unknown customer_code" do
      it "returns customer_not_found" do
        result = described_class.new.execute(customer_code: "CZZZZZ")
        expect(result).to include(error: "customer_not_found")
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec to confirm it fails**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/find_active_session_spec.rb
```

Expected: failures mentioning unknown keyword `customer_code`.

- [ ] **Step 3: Update the tool implementation**

Full replacement for `app/domains/assistant/services/assistant/tools/find_active_session.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class FindActiveSession < RubyLLM::Tool
      description "Return the customer's active in-session event, if any. " \
                  "Use before finish_session to look up the event_code."
      param :customer_code, type: :string, required: true, desc: "Customer code (e.g. C-ABC1)"

      def self.read? = true

      def self.write? = false

      def execute(customer_code:)
        customer = Customer::Record.find_by(code: customer_code)
        return {error: "customer_not_found"} unless customer

        event = Calendar::Event.status_in_session.where(customer: customer).first
        return {error: "no_active_session"} unless event

        {
          event_code: event.hashid,
          provider_code: event.owner.respond_to?(:code) ? event.owner.code : nil,
          provider_name: event.owner.respond_to?(:full_name) ? event.owner.full_name : nil,
          started_at: event.starts_at.iso8601,
          service_names: extract_service_names(event)
        }.compact
      end

      private

      def extract_service_names(event)
        return [] unless event.respond_to?(:services)

        event.services.map(&:name)
      rescue
        []
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to confirm it passes**

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/find_active_session_spec.rb
```

Expected: all examples pass.

- [ ] **Step 5: Run rubocop**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/assistant/tools/find_active_session.rb spec/domains/assistant/tools/find_active_session_spec.rb
```

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/tools/find_active_session.rb \
        spec/domains/assistant/tools/find_active_session_spec.rb
git commit -m "♻️ find_active_session: use customer_code param; drop event_id from return"
```

---

## Task 6: Update `dispatch_agent.rb` prompt

**Files:**
- Modify: `app/domains/assistant/services/assistant/dispatch_agent.rb`

Changes:
1. **Code identification** — add `Q` entry for Calendar::Event
2. **Session start rules** — rule 5 and rule 7 reference `event_id`/`customer_id`/`provider_id` → change to codes
3. **Building the ActorAgent prompt** — swap `id` references
4. **EXAMPLE 3** — update `prompt` field to use code params
5. **EXAMPLE 6/7** — already refer to tool calls without explicit param names; no change needed

- [ ] **Step 1: Apply the changes**

In `app/domains/assistant/services/assistant/dispatch_agent.rb`, make these targeted edits:

**Edit 1** — Add `Q` to the Code identification section (after the `I` line):

Old:
```
          I     → invoice
          SVC-  → catalog service (e.g. #SVC-HRCT → skip find_service, use code directly)
```
New:
```
          I     → invoice
          Q     → calendar event (e.g. #Qabc123 → start_queued_session / finish_session)
          SVC-  → catalog service (e.g. #SVC-HRCT → skip find_service, use code directly)
```

**Edit 2** — Session start rule 5, change `event_id` to `event_code`:

Old:
```
           for an :upcoming event). If already queued, skip queue_customer and instruct
           ActorAgent to call only start_queued_session with the existing event_id.
```
New:
```
           for an :upcoming event). If already queued, skip queue_customer and instruct
           ActorAgent to call only start_queued_session with the existing event_code.
```

**Edit 3** — Session start rule 7, change param names:

Old:
```
             (1) queue_customer(customer_id, provider_id, service_codes)
             (2) start_queued_session(event_id=<from step 1>, provider_id, service_codes)
```
New:
```
             (1) queue_customer(customer_code, provider_code, service_codes)
             (2) start_queued_session(event_code=<event_code from step 1>, provider_code, service_codes)
```

**Edit 4** — Building the ActorAgent prompt, remove `id or` from customer/provider lines, change `event_id`:

Old:
```
          - The resolved customer id or code (C-XYZ)
          - The resolved provider id or code (P-ABC), or note that any provider is acceptable
          - The resolved service code (SVC-XXX)
          - The exact tool chain to call and the order to call them
          - Any event_id already known from the confirmation exchange
```
New:
```
          - The resolved customer code (C-XYZ)
          - The resolved provider code (P-ABC), or note that any provider is acceptable
          - The resolved service code (SVC-XXX)
          - The exact tool chain to call and the order to call them
          - Any event_code already known from the confirmation exchange
```

**Edit 5** — EXAMPLE 3, update `prompt` field:

Old:
```
          "prompt": "Staff confirmed. Execute the following write tools in order:\n1. queue_customer(customer_id=\\"C-AAA1\\", provider_id=\\"P9N1Q\\", service_codes=[\\"SVC-HRCT\\"])\n2. start_queued_session(event_id=<returned by step 1>, provider_id=\\"P9N1Q\\", service_codes=[\\"SVC-HRCT\\"])\nDo not ask for confirmation again."
```
New:
```
          "prompt": "Staff confirmed. Execute the following write tools in order:\n1. queue_customer(customer_code=\\"C-AAA1\\", provider_code=\\"P9N1Q\\", service_codes=[\\"SVC-HRCT\\"])\n2. start_queued_session(event_code=<event_code returned by step 1>, provider_code=\\"P9N1Q\\", service_codes=[\\"SVC-HRCT\\"])\nDo not ask for confirmation again."
```

- [ ] **Step 2: Run rubocop on the file**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/assistant/dispatch_agent.rb
```

Fix any offenses.

- [ ] **Step 3: Commit**

```bash
git add app/domains/assistant/services/assistant/dispatch_agent.rb
git commit -m "📝 dispatch_agent: update prompt to code-based params (no integer IDs)"
```

---

## Task 7: Update `actor_agent.rb` prompt

**Files:**
- Modify: `app/domains/assistant/services/assistant/actor_agent.rb`

Changes: update all procedure guides to use code params instead of `_id` names.

- [ ] **Step 1: Apply the changes**

Make these targeted edits in `app/domains/assistant/services/assistant/actor_agent.rb`:

**Edit 1** — Session start (queue_customer → start_queued_session), Step 1 signature + return shape:

Old:
```
        Step 1 — call queue_customer(customer_id, provider_id, service_codes).
          Success: tool returns `{event_id: ..., customer_code: "C-AAA1", queue_position: N}`.
```
New:
```
        Step 1 — call queue_customer(customer_code, provider_code, service_codes).
          Success: tool returns `{event_code: "Qabc123", customer_code: "C-AAA1", queue_position: N}`.
```

**Edit 2** — Step 2 signature:

Old:
```
        Step 2 — call start_queued_session(event_id, provider_id, service_codes).
          Use the event_id from step 1's return value.
```
New:
```
        Step 2 — call start_queued_session(event_code, provider_code, service_codes).
          Use the event_code from step 1's return value.
```

**Edit 3** — Already queued procedure:

Old:
```
        When your task specifies an existing event_id:

        Call start_queued_session(event_id, provider_id, service_codes) only. Do not call queue_customer.
```
New:
```
        When your task specifies an existing event_code:

        Call start_queued_session(event_code, provider_code, service_codes) only. Do not call queue_customer.
```

**Edit 4** — Finish session procedure:

Old:
```
        Call finish_session(event_id).
```
New:
```
        Call finish_session(event_code).
```

**Edit 5** — Customer update procedure:

Old:
```
        Call update_customer(customer_id, changed_fields…).
```
New:
```
        Call update_customer(customer_code, changed_fields…).
```

- [ ] **Step 2: Run rubocop**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/assistant/actor_agent.rb
```

- [ ] **Step 3: Commit**

```bash
git add app/domains/assistant/services/assistant/actor_agent.rb
git commit -m "📝 actor_agent: update procedure guides to code-based params"
```

---

## Task 8: Update orchestrator flow spec stubs + re-record VCR cassettes

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`

The current stubs intercept `find_by(id:)` calls. After the tool changes, lookups use `find_by(code:)` (customer/provider) and `find_by_hashid` (events). The stubs must be updated to match, then all cassettes re-recorded.

- [ ] **Step 1: Update the stubs in `orchestrator_flows_spec.rb`**

Apply these changes to the stubs in each describe block:

**Walk-in session (v3_walk_in)** — replace the `Calendar::Event.find_by` stub:

Old:
```ruby
allow(Calendar::Event).to receive(:find_by).and_wrap_original do |orig, **args|
  next orig.call(**args) if args[:id].blank?
  Calendar::Event.status_upcoming.where(customer: john).order(:created_at).last ||
    orig.call(**args)
end
```
New:
```ruby
allow(Calendar::Event).to receive(:find_by_hashid).and_wrap_original do |orig, code|
  Calendar::Event.status_upcoming.where(customer: john).order(:created_at).last ||
    orig.call(code)
end
```

**Walk-in with busy provider (v3_walk_in_busy)** — update `find_by` stubs to check `code:` not `id:`:

Old:
```ruby
allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:id].present? ? john : orig.call(**args)
end
allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:id].present? ? alice : orig.call(**args)
end
```
New:
```ruby
allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:code].present? ? john : orig.call(**args)
end
allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:code].present? ? alice : orig.call(**args)
end
```

**Start queued session (v3_start_queued_session)** — replace customer/provider/event stubs:

Old:
```ruby
allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:id].present? ? john : orig.call(**args)
end
allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:id].present? ? alice : orig.call(**args)
end
allow(Calendar::Event).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:id].present? ? queued_event : orig.call(**args)
end
```
New:
```ruby
allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:code].present? ? john : orig.call(**args)
end
allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:code].present? ? alice : orig.call(**args)
end
allow(Calendar::Event).to receive(:find_by_hashid).and_return(queued_event)
```

**Finish session (v3_finish_session)** — replace customer/event stubs:

Old:
```ruby
allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:id].present? ? john : orig.call(**args)
end
allow(Calendar::Event).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:id].present? ? session[:event] : orig.call(**args)
end
```
New:
```ruby
allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:code].present? ? john : orig.call(**args)
end
allow(Calendar::Event).to receive(:find_by_hashid).and_return(session[:event])
```

**Find active session (v3_find_active_session)** — update customer stub:

Old:
```ruby
allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:id].present? ? john : orig.call(**args)
end
```
New:
```ruby
allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
  args[:code].present? ? john : orig.call(**args)
end
```

**Add item to order (v3_add_item_to_order)** — the customer stub in this block:

Old:
```ruby
# No customer stub in this block currently — add_item_to_order doesn't look up customer.
# No change needed here.
```
No change needed for this describe block — `add_item_to_order` doesn't do customer/provider/event lookups by ID.

- [ ] **Step 2: Re-record all orchestrator cassettes**

```bash
RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

This runs all 9 examples live against the real LLM APIs and writes fresh cassettes. Expect it to take 2–5 minutes. All examples should pass.

- [ ] **Step 3: Run the spec again on the fresh cassettes to confirm replay works**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: all 9 examples pass.

- [ ] **Step 4: Commit**

```bash
git add spec/domains/assistant/orchestrator_flows_spec.rb \
        spec/cassettes/features/assistant/
git commit -m "🧪 orchestrator_flows: update stubs for code-based tool params; re-record cassettes"
```

---

## Final check

After all tasks complete, run the full tool spec suite to confirm nothing was missed:

```bash
with-rvm bundle exec rspec spec/domains/assistant/tools/
```

Expected: all tool specs pass.
