# ReAct Assistant Agents Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a care_connect staff assistant on the `re_act` module — one root orchestrator (`ReAct::AssistantAgent`) delegating to three specialist sub-agents (`ReAct::BookingAgent`, `ReAct::ClerkAgent`, `ReAct::AnalyticsAgent`), each with fresh `ReAct::Domain::Ports::Tool` implementations ported from the existing v3 `Assistant::BookingAgent`/`Assistant::DeskAgent` tools.

**Architecture:** Every new file lives under `app/domains/re_act/agents/`, a new Zeitwerk autoload root collapsed into the `ReAct` namespace (confirmed against existing `services/`, `jobs/`, `models/` roots in `config/application.rb`). Tools are flat under `ReAct::Tools::*` so any agent can reuse any tool; agents subclass `ReAct::Agents::Base` (the existing DSL). Tools call the real data layer directly (`Customer::Record`, `Provider::Profile`, `Calendar::Event`) and, for analytics, the existing `Assistant::Analytics::Spec`/`Query` engine — reused, not re-derived. Write tools also call `Assistant::Broadcaster` (shared with v3) via a small mixin, and `ReAct::AgentRunJob` gains one line to flush it.

**Tech Stack:** Ruby on Rails, `ruby_llm`, `dry-monads`/`dry-struct` (already in place via `re_act`), RSpec + FactoryBot.

## Global Constraints

- Follow TDD: write the failing spec, watch it fail, implement, watch it pass, `rubocop`, commit — every task.
- All Ruby commands go through `with-rvm` (this machine sources RVM via a wrapper, not the shell profile).
- Never commit automatically unless told to for the session (already granted for this session).
- Freeze constant values; prefer symbols to strings for hash-structure defaults (both already followed by the ported code — do not regress).
- No changes anywhere under `spec/domains/assistant/` (v3) or its cassettes — this work is fully additive.
- Every tool: fresh `ReAct::Domain::Ports::Tool` subclass, `include Dry::Monads[:result]`, returns `Success(String|Hash)` / `Failure[:tool_error, msg]` — never a bare Hash with an `:error` key (that's the v3 convention; `re_act`'s is monadic, spec §4.2/§6.3).
- Every write tool that mutates a customer/provider-linked record includes `ReAct::Tools::Broadcasts` (Task 1) and calls `broadcast_customer`/`broadcast_provider`.

---

## Task 1: `Assistant::Broadcaster` wiring — `ReAct::Tools::Broadcasts` + `AgentRunJob#perform`

**Files:**
- Create: `app/domains/re_act/agents/tools/broadcasts.rb`
- Modify: `app/domains/re_act/jobs/agent_run_job.rb`
- Test: `spec/domains/re_act/agents/tools/broadcasts_spec.rb`
- Test: `spec/domains/re_act/jobs/agent_run_job_spec.rb` (add a case)

**Interfaces:**
- Produces: `ReAct::Tools::Broadcasts#broadcast_customer(customer)`, `#broadcast_provider(provider)` — every write tool in Tasks 4/5/10/11/12 includes this module and calls these methods.

- [ ] **Step 1: Write the failing spec for `Broadcasts`**

```ruby
# spec/domains/re_act/agents/tools/broadcasts_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Broadcasts do
  let(:includer) { Class.new { include ReAct::Tools::Broadcasts } }
  let(:tool) { includer.new }

  describe "#broadcast_customer" do
    it "appends the customer to Assistant::Broadcaster.customers" do
      customer = create(:customer_record)
      tool.broadcast_customer(customer)
      expect(Assistant::Broadcaster.customers).to include(customer)
    end

    it "does not append the same customer twice" do
      customer = create(:customer_record)
      2.times { tool.broadcast_customer(customer) }
      expect(Assistant::Broadcaster.customers.count(customer)).to eq(1)
    end
  end

  describe "#broadcast_provider" do
    it "appends the provider to Assistant::Broadcaster.providers" do
      provider = create(:provider_profile)
      tool.broadcast_provider(provider)
      expect(Assistant::Broadcaster.providers).to include(provider)
    end

    it "does not append the same provider twice" do
      provider = create(:provider_profile)
      2.times { tool.broadcast_provider(provider) }
      expect(Assistant::Broadcaster.providers.count(provider)).to eq(1)
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/broadcasts_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::Broadcasts`

- [ ] **Step 3: Implement `ReAct::Tools::Broadcasts`**

```ruby
# app/domains/re_act/agents/tools/broadcasts.rb
# frozen_string_literal: true

module ReAct
  module Tools
    # Shared with Assistant::Broadcaster (app/domains/assistant/services/broadcaster.rb)
    # — both agent stacks accumulate into the same CurrentAttributes buffer, so one
    # Assistant::Broadcaster.push (ReAct::AgentRunJob#perform) flushes writes from
    # either stack to the live UI (ChatChannel/ActionCable, not Turbo Streams).
    module Broadcasts
      def broadcast_customer(customer)
        return if customer.in?(Assistant::Broadcaster.customers)

        Assistant::Broadcaster.customers << customer
      end

      def broadcast_provider(provider)
        return if provider.in?(Assistant::Broadcaster.providers)

        Assistant::Broadcaster.providers << provider
      end
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/broadcasts_spec.rb`
Expected: PASS (4 examples)

- [ ] **Step 5: Write the failing spec case for `AgentRunJob` flushing the broadcaster**

Add to `spec/domains/re_act/jobs/agent_run_job_spec.rb`, inside the existing `RSpec.describe ReAct::AgentRunJob do` block (after the existing `before` block, alongside the other `it` blocks):

```ruby
  it "flushes Assistant::Broadcaster once after the run" do
    allow(Assistant::Broadcaster).to receive(:push)

    described_class.perform_now(account.id, chat_id: chat.id, run_at: 1.0)

    expect(Assistant::Broadcaster).to have_received(:push).once
  end
```

- [ ] **Step 6: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/agent_run_job_spec.rb -e "flushes Assistant::Broadcaster"`
Expected: FAIL — `(Assistant::Broadcaster).push(*(any args))` expected 1 time, received 0 times

- [ ] **Step 7: Add the flush call to `AgentRunJob#perform`**

In `app/domains/re_act/jobs/agent_run_job.rb`, the `perform` method currently reads:

```ruby
    def perform(account_id, chat_id:, run_at:, decision: nil)
      account              = Account.find(account_id)
      organization         = account.current_tenant
      Current.account      = account
      Current.organization = organization

      organization.switch do
        chat     = Chat.find(chat_id)
        set_sentry_context(chat)
        envelope = instrument_run(chat, run_at, decision)
        clear_fence(chat, envelope)
        Rails.logger.info("[ReAct::AgentRunJob] chat=#{chat.id} status=#{envelope[:status]}")
      end
    end
```

Change it to add the flush right after `instrument_run` returns, mirroring `Assistant::Orchestrator::Actor#run_actor`'s `Broadcaster.push` call after its transaction:

```ruby
    def perform(account_id, chat_id:, run_at:, decision: nil)
      account              = Account.find(account_id)
      organization         = account.current_tenant
      Current.account      = account
      Current.organization = organization

      organization.switch do
        chat     = Chat.find(chat_id)
        set_sentry_context(chat)
        envelope = instrument_run(chat, run_at, decision)
        Assistant::Broadcaster.push
        clear_fence(chat, envelope)
        Rails.logger.info("[ReAct::AgentRunJob] chat=#{chat.id} status=#{envelope[:status]}")
      end
    end
```

- [ ] **Step 8: Run the full job spec file, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/agent_run_job_spec.rb`
Expected: PASS (all examples, including the new one)

- [ ] **Step 9: Rubocop the changed files**

Run: `with-rvm bin/rubocop app/domains/re_act/agents/tools/broadcasts.rb app/domains/re_act/jobs/agent_run_job.rb`
Expected: no offenses (fix any that appear)

- [ ] **Step 10: Commit**

```bash
git add app/domains/re_act/agents/tools/broadcasts.rb app/domains/re_act/jobs/agent_run_job.rb \
        spec/domains/re_act/agents/tools/broadcasts_spec.rb spec/domains/re_act/jobs/agent_run_job_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 1: Broadcaster wiring (Tools::Broadcasts + AgentRunJob flush)

EOF
)"
```

---

## Task 2: `ReAct::Tools::BookingHelpers` (shared parse/lookup helpers)

**Files:**
- Create: `app/domains/re_act/agents/tools/booking_helpers.rb`
- Test: `spec/domains/re_act/agents/tools/booking_helpers_spec.rb`

**Interfaces:**
- Produces: `ReAct::Tools::BookingHelpers#parse_datetime(value)` (String → Time or nil) and
  `#find_booking(booking_code)` (String → Calendar::Event or nil) — included by Task 11
  (`BookAppointment`, `parse_datetime` only), Task 12 (`CancelBooking`, `find_booking` only),
  and Task 13 (`RescheduleBooking`, both).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/booking_helpers_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::BookingHelpers do
  let(:includer) { Class.new { include ReAct::Tools::BookingHelpers } }
  let(:helper) { includer.new }

  describe "#parse_datetime" do
    it "parses a valid ISO8601 date-time" do
      expect(helper.parse_datetime("2026-07-14T10:00:00+08:00")).to eq(Time.zone.parse("2026-07-14T10:00:00+08:00"))
    end

    it "returns nil for an unparseable value" do
      expect(helper.parse_datetime("not a date")).to be_nil
    end
  end

  describe "#find_booking" do
    let!(:carl) { create(:customer_record) }
    let!(:alice) { create(:provider_profile) }
    let(:monday) { Date.current.next_occurring(:monday) }
    let!(:booking) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10)) }

    it "finds a booking by its hashid" do
      expect(helper.find_booking(booking.hashid)).to eq(booking)
    end

    it "returns nil for an unknown code" do
      expect(helper.find_booking("QZZZZZ")).to be_nil
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/booking_helpers_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::BookingHelpers`

- [ ] **Step 3: Implement the shared module**

```ruby
# app/domains/re_act/agents/tools/booking_helpers.rb
# frozen_string_literal: true

module ReAct
  module Tools
    # Shared by the three Calendar::Event-mutating tools (BookAppointment,
    # CancelBooking, RescheduleBooking) — extracted so the parse/lookup logic
    # has one source of truth across all three (design doc §3 revised).
    module BookingHelpers
      def parse_datetime(value)
        Time.zone.parse(value)
      rescue ArgumentError, TypeError
        nil
      end

      def find_booking(booking_code)
        result = Calendar::Event.find_by_hashid(booking_code)
        result.is_a?(Array) ? nil : result
      rescue ActiveRecord::RecordNotFound, Hashids::InputError
        nil
      end
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/booking_helpers_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/booking_helpers.rb
git add app/domains/re_act/agents/tools/booking_helpers.rb spec/domains/re_act/agents/tools/booking_helpers_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 2: ReAct::Tools::BookingHelpers (shared parse/lookup helpers)

EOF
)"
```

---

## Task 3: `ReAct::Tools::FindProvider` (shared: booking + clerk)

**Files:**
- Create: `app/domains/re_act/agents/tools/find_provider.rb`
- Test: `spec/domains/re_act/agents/tools/find_provider_spec.rb`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `ReAct::Tools::FindProvider.new` — used by Task 15 (`BookingAgent`) and Task 16 (`ClerkAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/find_provider_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::FindProvider do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

    it "returns matches with id, code, full_name, currently_busy, next_free_at" do
      result = tool.call(context: tool_context, query: "Alice")
      expect(result).to be_success
      expect(result.value![:matches].first).to include(
        id: alice.id, code: alice.code, full_name: "Alice Cruz", currently_busy: false, next_free_at: nil
      )
    end

    it "marks currently_busy: true when the provider has an in_session event" do
      customer = create(:customer_record, name: "Bob Patient")
      Calendar::Event.enqueue_and_start!(customer:, provider: alice, title: "Walk-in")

      result = tool.call(context: tool_context, query: "Alice")
      expect(result.value![:matches].first[:currently_busy]).to be true
      expect(result.value![:matches].first[:next_free_at]).to be_present
    end

    it "resolves an exact provider code directly, skipping the hybrid search" do
      expect(Provider::Profile).not_to receive(:hybrid_search)
      result = tool.call(context: tool_context, query: alice.code)
      expect(result.value![:matches].size).to eq(1)
    end

    it "returns a failure when nothing matches" do
      result = tool.call(context: tool_context, query: "nobody-providers-zzz")
      expect(result).to eq(Failure[:tool_error, "no matches for provider 'nobody-providers-zzz'"])
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/find_provider_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::FindProvider`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/find_provider.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class FindProvider < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "find_provider"
      def description = "Look up providers by name or code. Returns availability status."

      def schema
        {query: {type: :string, description: "provider name fragment or code", required: true}}
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, query:)
        if (provider = find_by_code(query))
          return Success({matches: [payload(provider)]})
        end

        records = Provider::Profile.hybrid_search(query, match: "name", limit: 5)
        return Failure[:tool_error, "no matches for provider '#{query}'"] if records.empty?

        Success({matches: records.map { |p| payload(p) }})
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def find_by_code(query)
        code = query.to_s.strip
        return nil if code.blank?

        Provider::Profile.find_by(code:)
      end

      def payload(provider)
        in_session_event = current_in_session_event(provider)
        {
          id: provider.id,
          code: provider.code,
          full_name: provider.full_name,
          currently_busy: in_session_event.present?,
          next_free_at: in_session_event&.ends_at&.iso8601
        }
      end

      def current_in_session_event(provider)
        provider.bookings.status_in_session.order(:ends_at).first
      rescue => e
        Rails.logger.warn("[ReAct::Tools::FindProvider] busy-check failed: #{e.class}: #{e.message}")
        nil
      end
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/find_provider_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/find_provider.rb
git add app/domains/re_act/agents/tools/find_provider.rb spec/domains/re_act/agents/tools/find_provider_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 3: ReAct::Tools::FindProvider

EOF
)"
```

---

## Task 4: `ReAct::Tools::FindCustomer`

**Files:**
- Create: `app/domains/re_act/agents/tools/find_customer.rb`
- Test: `spec/domains/re_act/agents/tools/find_customer_spec.rb`

**Interfaces:**
- Produces: `ReAct::Tools::FindCustomer.new` — used by Task 16 (`ClerkAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/find_customer_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::FindCustomer do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "clerk", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:customer) { create(:customer_record, name: "Portia Mendez") }

    it "returns id, code, full_name, phone, email, patronage for each match" do
      result = tool.call(context: tool_context, query: "Portia")
      expect(result.value![:matches].first).to include(
        id: customer.id, code: customer.code, full_name: "Portia Mendez",
        phone: customer.msisdn, email: customer.email, patronage: :regular
      )
    end

    it "labels an anonymous today walk-in as :walkin" do
      walkin = create(:customer_record, name: "Patronage Walkin", email: nil, msisdn: nil)
      result = tool.call(context: tool_context, query: "Patronage Walkin")
      expect(result.value![:matches].first[:patronage]).to eq(:walkin)
    end

    it "excludes an anonymous customer created yesterday" do
      old = travel_to(1.day.ago) { create(:customer_record, name: "Vordak Excluded", email: nil, msisdn: nil) }
      result = tool.call(context: tool_context, query: "Vordak")
      ids = result.success? ? result.value![:matches].map { |m| m[:id] } : []
      expect(ids).not_to include(old.id)
    end

    it "prefers identified matches over anonymous walk-ins when both are present" do
      identified = create(:customer_record, name: "Merikus Regular")
      walkin     = create(:customer_record, name: "Merikus Walkin", email: nil, msisdn: nil)

      result = tool.call(context: tool_context, query: "Merikus")
      ids    = result.value![:matches].map { |m| m[:id] }
      expect(ids).to include(identified.id)
      expect(ids).not_to include(walkin.id)
    end

    it "caps at 5 matches and marks truncated" do
      7.times { |n| create(:customer_record, name: "Kellephon Person #{n}") }
      result = tool.call(context: tool_context, query: "Kellephon")
      expect(result.value![:matches].size).to eq(5)
      expect(result.value![:truncated]).to be true
    end

    it "returns a failure when nothing matches" do
      result = tool.call(context: tool_context, query: "nobody-xyz-zzz-999")
      expect(result).to eq(Failure[:tool_error, "no customer matches for 'nobody-xyz-zzz-999'"])
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/find_customer_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::FindCustomer`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/find_customer.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class FindCustomer < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "find_customer"

      def description
        "Look up customers by name, code, or phone. Returns up to 5 matches. Each match " \
          "includes: code, full_name, phone, email, and patronage (:regular = has email/phone " \
          "on file; :walkin = anonymous walk-in today, no contact info)."
      end

      def schema
        {query: {type: :string, description: "name fragment, code (e.g. CXYZ), or phone digits", required: true}}
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, query:)
        customers = scope.hybrid_search(query, match: "name", limit: 8)
        return Failure[:tool_error, "no customer matches for '#{query}'"] if customers.empty?

        identified = customers.select(&:identified?)
        matches    = identified.any? ? identified : customers

        Success({matches: matches.first(5).map { |c| payload(c) }, truncated: customers.size > 5})
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def scope
        Customer::Record.identified.or(Customer::Record.anonymous.today)
      end

      def payload(customer)
        {
          id: customer.id,
          code: customer.code,
          full_name: customer.full_name,
          phone: customer.msisdn,
          email: customer.email,
          patronage: customer.patronage
        }
      end
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/find_customer_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/find_customer.rb
git add app/domains/re_act/agents/tools/find_customer.rb spec/domains/re_act/agents/tools/find_customer_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 4: ReAct::Tools::FindCustomer

EOF
)"
```

---

## Task 5: `ReAct::Tools::CreateCustomer`

**Files:**
- Create: `app/domains/re_act/agents/tools/create_customer.rb`
- Test: `spec/domains/re_act/agents/tools/create_customer_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::Broadcasts` (Task 1).
- Produces: `ReAct::Tools::CreateCustomer.new` — used by Task 16 (`ClerkAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/create_customer_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::CreateCustomer do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "clerk", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable (auto-runs, matches v3 trusted? true)" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    it "creates a Customer::Record and returns its code + summary" do
      expect do
        result = tool.call(context: tool_context, full_name: "Jane Doe")
        expect(result.value![:code]).to be_a(String)
        expect(result.value![:summary]).to match(/Jane Doe/)
      end.to change(Customer::Record, :count).by(1)
    end

    it "sets msisdn when phone is given" do
      tool.call(context: tool_context, full_name: "Jane Doe", phone: "+639171234567")
      expect(Customer::Record.last.msisdn).to eq("+639171234567")
    end

    it "broadcasts the created customer" do
      allow(tool).to receive(:broadcast_customer)
      tool.call(context: tool_context, full_name: "Jane Doe")
      expect(tool).to have_received(:broadcast_customer).with(an_instance_of(Customer::Record))
    end

    it "returns a failure for a duplicate phone" do
      existing = create(:customer_record, name: "Jane Doe", msisdn: "+639171234567")
      result   = tool.call(context: tool_context, full_name: "Jane Doe", phone: "+639171234567")
      expect(result).to eq(Failure[:tool_error, "phone already belongs to #{existing.full_name} (#{existing.code})"])
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/create_customer_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::CreateCustomer`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/create_customer.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class CreateCustomer < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts

      def name = "create_customer"
      def description = "Create a new customer."

      def schema
        {
          full_name: {type: :string, description: "Customer full name", required: true},
          phone: {type: :string, description: "Optional phone number (E.164, e.g. +639171234567)"},
          email: {type: :string, description: "Optional email"}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, full_name:, phone: nil, email: nil)
        if (dup = find_duplicate(phone))
          return Failure[:tool_error, "phone already belongs to #{dup.full_name} (#{dup.code})"]
        end

        customer = build_customer(full_name:, phone:, email:)
        broadcast_customer(customer)

        Success({id: customer.id, code: customer.code, summary: "Created #{customer.full_name} (#{customer.code})"})
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def build_customer(full_name:, phone:, email:)
        customer        = Customer::Record.new(name: full_name)
        customer.msisdn = phone if phone.present?
        customer.email  = email if email.present?
        customer.save!
        customer
      end

      def find_duplicate(phone)
        return nil if phone.blank?

        Customer::Record.find_by(msisdn: phone)
      end
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/create_customer_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/create_customer.rb
git add app/domains/re_act/agents/tools/create_customer.rb spec/domains/re_act/agents/tools/create_customer_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 5: ReAct::Tools::CreateCustomer

EOF
)"
```

---

## Task 6: `ReAct::Tools::UpdateCustomer`

**Files:**
- Create: `app/domains/re_act/agents/tools/update_customer.rb`
- Test: `spec/domains/re_act/agents/tools/update_customer_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::Broadcasts` (Task 1).
- Produces: `ReAct::Tools::UpdateCustomer.new` — used by Task 16 (`ClerkAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/update_customer_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::UpdateCustomer do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "clerk", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is confirmable (gated, matches v3 trusted? false)" do
    expect(tool.confirmable?).to be(true)
  end

  describe "#call" do
    let!(:john) { create(:customer_record, name: "John Smith") }

    it "updates full_name and returns changed_fields" do
      result = tool.call(context: tool_context, customer_code: john.code, full_name: "John Doe")
      expect(result.value![:changed_fields]).to include("full_name")
      expect(john.reload.full_name).to eq("John Doe")
    end

    it "updates phone and email when given" do
      tool.call(context: tool_context, customer_code: john.code, phone: "+639179999999", email: "jd@example.com")
      john.reload
      expect(john.msisdn).to eq("+639179999999")
      expect(john.email).to eq("jd@example.com")
    end

    it "broadcasts the updated customer" do
      allow(tool).to receive(:broadcast_customer)
      tool.call(context: tool_context, customer_code: john.code, full_name: "John Doe")
      expect(tool).to have_received(:broadcast_customer).with(john)
    end

    it "returns a failure for an unknown customer_code" do
      result = tool.call(context: tool_context, customer_code: "CZZZZZ", full_name: "anything")
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'CZZZZZ'"])
    end

    it "returns a failure when nothing changed" do
      result = tool.call(context: tool_context, customer_code: john.code)
      expect(result).to eq(Failure[:tool_error, "no changes given"])
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/update_customer_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::UpdateCustomer`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/update_customer.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class UpdateCustomer < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts

      def name = "update_customer"
      def description = "Update an existing customer's fields."
      def confirmable? = true

      def schema
        {
          customer_code: {type: :string, description: "Customer code (e.g. CABC1)", required: true},
          full_name: {type: :string, description: "New full name"},
          phone: {type: :string, description: "New phone number"},
          email: {type: :string, description: "New email"}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument, Metrics/ParameterLists
      def call(context:, customer_code:, full_name: nil, phone: nil, email: nil)
        customer = Customer::Record.find_by_hashid(customer_code)
        return Failure[:tool_error, "no customer found for code '#{customer_code}'"] unless customer

        changed = apply_changes(customer, full_name, phone, email)
        return Failure[:tool_error, "no changes given"] if changed.empty?

        customer.save!
        broadcast_customer(customer)

        Success({code: customer.code, changed_fields: changed, summary: summarize(customer, changed)})
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Lint/UnusedMethodArgument, Metrics/ParameterLists

      private

      def apply_changes(customer, full_name, phone, email)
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
        changed
      end

      def summarize(customer, changed)
        "Updated #{customer.full_name} (#{customer.code}): #{changed.join(", ")}"
      end
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/update_customer_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/update_customer.rb
git add app/domains/re_act/agents/tools/update_customer.rb spec/domains/re_act/agents/tools/update_customer_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 6: ReAct::Tools::UpdateCustomer

EOF
)"
```

---

## Task 7: `ReAct::Tools::FindService`

**Files:**
- Create: `app/domains/re_act/agents/tools/find_service.rb`
- Test: `spec/domains/re_act/agents/tools/find_service_spec.rb`

**Interfaces:**
- Produces: `ReAct::Tools::FindService.new` — used by Task 16 (`ClerkAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/find_service_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::FindService do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "clerk", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    it "returns matches with code, name, price_cents, currency" do
      haircut = create(:catalog_service, name: "Haircut Premium")
      result  = tool.call(context: tool_context, query: "Haircut")

      expect(result.value![:matches].first).to include(
        code: haircut.code, name: "Haircut Premium", price_cents: haircut.price_cents, currency: haircut.price_currency
      )
    end

    it "returns a failure when nothing matches" do
      result = tool.call(context: tool_context, query: "nonexistent-service-zzz")
      expect(result).to eq(Failure[:tool_error, "no service matches for 'nonexistent-service-zzz'"])
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/find_service_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::FindService`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/find_service.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class FindService < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "find_service"
      def description = "Look up bookable services by name. Returns price details."

      def schema
        {query: {type: :string, description: "service name fragment or code", required: true}}
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, query:)
        records = Catalog::Service.hybrid_search(query, match: "name", limit: 5)
        return Failure[:tool_error, "no service matches for '#{query}'"] if records.empty?

        Success({matches: records.map { |s| payload(s) }})
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def payload(service)
        {id: service.id, code: service.code, name: service.name, price_cents: service.price_cents, currency: service.price_currency}
      end
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/find_service_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/find_service.rb
git add app/domains/re_act/agents/tools/find_service.rb spec/domains/re_act/agents/tools/find_service_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 7: ReAct::Tools::FindService

EOF
)"
```

---

## Task 8: `ReAct::Tools::ListAvailableProviders`

**Files:**
- Create: `app/domains/re_act/agents/tools/list_available_providers.rb`
- Test: `spec/domains/re_act/agents/tools/list_available_providers_spec.rb`

**Interfaces:**
- Produces: `ReAct::Tools::ListAvailableProviders.new` — used by Task 15 (`BookingAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/list_available_providers_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::ListAvailableProviders do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:bob) { create(:provider_profile, name: "Bob Tan") }
    let!(:carl) { create(:customer_record, name: "Carl Walk-In") }

    it "returns id, code, full_name for every available provider" do
      result = tool.call(context: tool_context)
      names  = result.value![:providers].map { |p| p[:full_name] }
      expect(names).to contain_exactly("Alice Cruz", "Bob Tan")
      expect(result.value![:providers].first.keys).to contain_exactly(:id, :code, :full_name)
    end

    it "excludes a provider currently in session" do
      Calendar::Event.enqueue_and_start!(customer: carl, provider: alice, title: Customer.t(:appointment, name: carl.full_name))
      result = tool.call(context: tool_context)
      expect(result.value![:providers].map { |p| p[:full_name] }).to eq(["Bob Tan"])
    end

    it "returns a failure when every provider is in session" do
      other = create(:customer_record, name: "Maria Other")
      Calendar::Event.enqueue_and_start!(customer: carl, provider: alice, title: Customer.t(:appointment, name: carl.full_name))
      Calendar::Event.enqueue_and_start!(customer: other, provider: bob, title: Customer.t(:appointment, name: other.full_name))

      result = tool.call(context: tool_context)
      expect(result).to eq(Failure[:tool_error, "no providers currently available"])
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/list_available_providers_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::ListAvailableProviders`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/list_available_providers.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class ListAvailableProviders < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "list_available_providers"

      def description
        "List providers who are currently available (not in a session). Returns up to 5. " \
          "Use when no provider is named in a booking request."
      end

      def schema = {}

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:)
        available = Provider::Profile.available_on(datetime: Time.zone.now.all_day)
        busy_ids  = Calendar::Event.status_in_session.where(owner_type: "Provider::Profile").pluck(:owner_id)
        records   = available.where.not(id: busy_ids).order(:id).limit(5)
        return Failure[:tool_error, "no providers currently available"] if records.empty?

        Success({providers: records.map { |p| {id: p.id, code: p.code, full_name: p.full_name} }})
      end
      # rubocop:enable Lint/UnusedMethodArgument
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/list_available_providers_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/list_available_providers.rb
git add app/domains/re_act/agents/tools/list_available_providers.rb spec/domains/re_act/agents/tools/list_available_providers_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 8: ReAct::Tools::ListAvailableProviders

EOF
)"
```

---

## Task 9: `ReAct::Tools::ListAvailableSlots`

**Files:**
- Create: `app/domains/re_act/agents/tools/list_available_slots.rb`
- Test: `spec/domains/re_act/agents/tools/list_available_slots_spec.rb`

**Interfaces:**
- Produces: `ReAct::Tools::ListAvailableSlots.new` — used by Task 15 (`BookingAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/list_available_slots_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::ListAvailableSlots do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 12, slots: 1) }

    it "returns every open hourly slot within the working hour block" do
      result = tool.call(context: tool_context, provider_code: alice.code, date: monday.iso8601)
      expect(result.value![:provider_code]).to eq(alice.code)
      expect(result.value![:slots]).to eq([9, 10, 11].map { |h| monday.in_time_zone.change(hour: h).iso8601 })
    end

    it "excludes a slot already at capacity" do
      Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
      result = tool.call(context: tool_context, provider_code: alice.code, date: monday.iso8601)
      expect(result.value![:slots]).not_to include(monday.in_time_zone.change(hour: 10).iso8601)
    end

    it "returns a failure for an unknown provider_code" do
      result = tool.call(context: tool_context, provider_code: "PZZZZZ", date: monday.iso8601)
      expect(result).to eq(Failure[:tool_error, "no provider found for code 'PZZZZZ'"])
    end

    it "returns a failure for an unparseable date" do
      result = tool.call(context: tool_context, provider_code: alice.code, date: "not a date")
      expect(result).to eq(Failure[:tool_error, "'not a date' is not a valid ISO8601 date"])
    end

    it "returns a failure when the provider has no working hours that weekday" do
      tuesday = monday + 1.day
      result  = tool.call(context: tool_context, provider_code: alice.code, date: tuesday.iso8601)
      expect(result).to eq(Failure[:tool_error, "provider has no working hours on #{tuesday.iso8601}"])
    end

    it "returns a failure when every hour is at capacity" do
      [9, 10, 11].each { |h| Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: h)) }
      result = tool.call(context: tool_context, provider_code: alice.code, date: monday.iso8601)
      expect(result).to eq(Failure[:tool_error, "no open slots for #{monday.iso8601}"])
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/list_available_slots_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::ListAvailableSlots`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/list_available_slots.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class ListAvailableSlots < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "list_available_slots"

      def description
        "List open appointment slots for a provider on a given date. Use before " \
          "book_appointment when no specific time was named."
      end

      def schema
        {
          provider_code: {type: :string, description: "Provider code (e.g. PABC1)", required: true},
          date: {type: :string, description: "ISO8601 date to check (e.g. 2026-07-14)", required: true}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, provider_code:, date:)
        provider = Provider::Profile.find_by(code: provider_code)
        return Failure[:tool_error, "no provider found for code '#{provider_code}'"] unless provider

        parsed_date = parse_date(date)
        return Failure[:tool_error, "'#{date}' is not a valid ISO8601 date"] unless parsed_date

        working_hours = provider.working_hours.where(wday: parsed_date.wday)
        return Failure[:tool_error, "provider has no working hours on #{parsed_date.iso8601}"] if working_hours.none?

        slots = working_hours.flat_map { |wh| open_slots_for(provider, parsed_date, wh) }
        return Failure[:tool_error, "no open slots for #{parsed_date.iso8601}"] if slots.empty?

        Success({provider_code: provider.code, date: parsed_date.iso8601, slots: slots.first(10)})
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def parse_date(value)
        Date.parse(value)
      rescue ArgumentError, TypeError
        nil
      end

      def open_slots_for(provider, date, working_hour)
        (working_hour.opening...working_hour.closing).filter_map do |hour|
          candidate = date.in_time_zone.change(hour:)
          candidate.iso8601 if provider.events.booked_slot_availability(candidate).success?
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/list_available_slots_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/list_available_slots.rb
git add app/domains/re_act/agents/tools/list_available_slots.rb spec/domains/re_act/agents/tools/list_available_slots_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 9: ReAct::Tools::ListAvailableSlots

EOF
)"
```

---

## Task 10: `ReAct::Tools::ListBookings`

**Files:**
- Create: `app/domains/re_act/agents/tools/list_bookings.rb`
- Test: `spec/domains/re_act/agents/tools/list_bookings_spec.rb`

**Interfaces:**
- Produces: `ReAct::Tools::ListBookings.new` — used by Task 15 (`BookingAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/list_bookings_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::ListBookings do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }
    let!(:booking) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10)) }

    it "lists a customer's bookings" do
      result = tool.call(context: tool_context, customer_code: carl.code)
      expect(result.value![:total]).to eq(1)
      expect(result.value![:bookings].first).to include(
        booking_code: booking.hashid, customer_code: carl.code, provider_code: alice.code, status: "tentative"
      )
    end

    it "lists a provider's bookings" do
      result = tool.call(context: tool_context, provider_code: alice.code)
      expect(result.value![:bookings].map { |b| b[:booking_code] }).to include(booking.hashid)
    end

    it "filters by status" do
      booking.status_cancelled!
      result = tool.call(context: tool_context, customer_code: carl.code, status: "cancelled")
      expect(result.value![:bookings].map { |b| b[:booking_code] }).to eq([booking.hashid])
    end

    it "returns a failure when neither code is given" do
      result = tool.call(context: tool_context)
      expect(result).to eq(Failure[:tool_error, "provide at least one of customer_code/provider_code"])
    end

    it "returns a failure for an unrecognized status" do
      result = tool.call(context: tool_context, customer_code: carl.code, status: "bogus")
      expect(result).to eq(Failure[:tool_error, "invalid status 'bogus'"])
    end

    it "returns a failure for an unknown customer_code" do
      result = tool.call(context: tool_context, customer_code: "CZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'CZZZZZ'"])
    end

    it "returns a failure when the customer has no bookings" do
      other  = create(:customer_record)
      result = tool.call(context: tool_context, customer_code: other.code)
      expect(result).to eq(Failure[:tool_error, "no bookings found"])
    end

    it "reports the true total even when it exceeds the capped list" do
      11.times { |n| Calendar::Event.book!(customer: carl, provider: alice, starts_at: (monday + (n + 1).days).change(hour: 10)) }
      result = tool.call(context: tool_context, customer_code: carl.code)
      expect(result.value![:total]).to eq(12)
      expect(result.value![:bookings].size).to eq(10)
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/list_bookings_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::ListBookings`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/list_bookings.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class ListBookings < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "list_bookings"

      def description
        "List a customer's and/or provider's bookings — past, current, or future. " \
          "Provide at least one of customer_code/provider_code."
      end

      def schema
        {
          customer_code: {type: :string, description: "Customer code (e.g. CABC1)"},
          provider_code: {type: :string, description: "Provider code (e.g. PABC1)"},
          status: {type: :string, description: "Filter by status: tentative, upcoming, in_session, occured, or cancelled. Omit for all."}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, customer_code: nil, provider_code: nil, status: nil)
        error = validation_failure(customer_code, provider_code, status)
        return error if error

        customer = Customer::Record.find_by_hashid(customer_code) if customer_code.present?
        return Failure[:tool_error, "no customer found for code '#{customer_code}'"] if customer_code.present? && customer.nil?

        provider = Provider::Profile.find_by(code: provider_code) if provider_code.present?
        return Failure[:tool_error, "no provider found for code '#{provider_code}'"] if provider_code.present? && provider.nil?

        scope = scoped_events(customer, provider, status)
        return Failure[:tool_error, "no bookings found"] if scope.none?

        Success({bookings: scope.limit(10).map { |e| payload(e) }, total: scope.count})
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def validation_failure(customer_code, provider_code, status)
        if customer_code.blank? && provider_code.blank?
          return Failure[:tool_error, "provide at least one of customer_code/provider_code"]
        end
        return Failure[:tool_error, "invalid status '#{status}'"] if status.present? && Calendar::Event.statuses.exclude?(status)

        nil
      end

      def scoped_events(customer, provider, status)
        scope = Calendar::Event.order(starts_at: :desc)
        scope = scope.where(customer:) if customer
        scope = scope.where(owner: provider) if provider
        scope = scope.where(status:) if status.present?
        scope
      end

      def payload(event)
        {
          booking_code: event.hashid,
          customer_code: event.customer_code,
          customer_name: event.customer_full_name,
          provider_code: event.pro_code,
          provider_name: event.pro_full_name,
          schedule: event.schedule,
          status: event.status,
          service: event.service
        }
      end
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/list_bookings_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/list_bookings.rb
git add app/domains/re_act/agents/tools/list_bookings.rb spec/domains/re_act/agents/tools/list_bookings_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 10: ReAct::Tools::ListBookings

EOF
)"
```

---

## Task 11: `ReAct::Tools::BookAppointment`

**Files:**
- Create: `app/domains/re_act/agents/tools/book_appointment.rb`
- Test: `spec/domains/re_act/agents/tools/book_appointment_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::Broadcasts` (Task 1), `ReAct::Tools::BookingHelpers#parse_datetime` (Task 2).
- Produces: `ReAct::Tools::BookAppointment.new` — used by Task 15 (`BookingAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/book_appointment_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::BookAppointment do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable (auto-runs, matches v3 trusted? true)" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }
    let(:starts_at) { monday.in_time_zone.change(hour: 10) }

    before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1) }

    it "creates a tentative Calendar::Event and returns its details" do
      expect do
        result = tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)
        expect(result.value![:customer_code]).to eq(carl.code)
        expect(result.value![:provider_code]).to eq(alice.code)
        expect(result.value![:ends_at]).to eq((starts_at + 1.hour).iso8601)
        expect(result.value![:summary]).to match(/Carl Booking/).and match(/Alice Cruz/)
      end.to change(Calendar::Event, :count).by(1)

      created = Calendar::Event.order(:created_at).last
      expect(created).to be_status_tentative
    end

    it "accepts duration_minutes" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601, duration_minutes: 30)
      expect(result.value![:ends_at]).to eq((starts_at + 30.minutes).iso8601)
    end

    it "broadcasts the customer and provider" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)
      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
    end

    it "returns a failure for an unknown customer_code" do
      result = tool.call(context: tool_context, customer_code: "CZZZZZ", provider_code: alice.code, starts_at: starts_at.iso8601)
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'CZZZZZ'"])
    end

    it "returns a failure for an unknown provider_code" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: "PZZZZZ", starts_at: starts_at.iso8601)
      expect(result).to eq(Failure[:tool_error, "no provider found for code 'PZZZZZ'"])
    end

    it "returns a failure for an unparseable starts_at" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: "not a date")
      expect(result).to eq(Failure[:tool_error, "'not a date' is not a valid ISO8601 date-time"])
    end

    it "returns a failure when the slot is at capacity" do
      tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)
      other = create(:customer_record, name: "Dee Other")

      result = tool.call(context: tool_context, customer_code: other.code, provider_code: alice.code, starts_at: starts_at.iso8601)
      expect(result.failure?).to be(true)
      expect(result.failure[0]).to eq(:tool_error)
      expect(result.failure[1]).to be_present
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/book_appointment_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::BookAppointment`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/book_appointment.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class BookAppointment < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include BookingHelpers

      def name = "book_appointment"

      def description
        "Schedule a future appointment for a customer with a provider (not today's walk-in " \
          "queue). Reports back a conflict reason if the time is unavailable so a different " \
          "time can be proposed."
      end

      def schema
        {
          customer_code: {type: :string, description: "Customer code (e.g. CABC1)", required: true},
          provider_code: {type: :string, description: "Provider code (e.g. PABC1)", required: true},
          starts_at: {
            type: :string,
            description: "ISO8601 date-time for the appointment start (e.g. 2026-07-14T14:00:00+08:00)",
            required: true
          },
          duration_minutes: {type: :integer, description: "Appointment length in minutes. Omit for the default (60)."}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument, Metrics/ParameterLists
      def call(context:, customer_code:, provider_code:, starts_at:, duration_minutes: nil)
        customer = Customer::Record.find_by_hashid(customer_code)
        return Failure[:tool_error, "no customer found for code '#{customer_code}'"] unless customer

        provider = Provider::Profile.find_by(code: provider_code)
        return Failure[:tool_error, "no provider found for code '#{provider_code}'"] unless provider

        parsed_starts_at = parse_datetime(starts_at)
        return Failure[:tool_error, "'#{starts_at}' is not a valid ISO8601 date-time"] unless parsed_starts_at

        event = Calendar::Event.book!(
          customer:, provider:, starts_at: parsed_starts_at,
          ends_at: duration_minutes ? parsed_starts_at + duration_minutes.minutes : nil
        )
        broadcast_customer(customer)
        broadcast_provider(provider)

        Success({
          booking_code: event.hashid,
          customer_code: customer.code,
          provider_code: provider.code,
          starts_at: event.starts_at.iso8601,
          ends_at: event.ends_at.iso8601,
          summary: "Booked #{customer.full_name} with #{provider.full_name} for #{event.schedule}"
        })
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Lint/UnusedMethodArgument, Metrics/ParameterLists
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/book_appointment_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/book_appointment.rb
git add app/domains/re_act/agents/tools/book_appointment.rb spec/domains/re_act/agents/tools/book_appointment_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 11: ReAct::Tools::BookAppointment

EOF
)"
```

---

## Task 12: `ReAct::Tools::CancelBooking`

**Files:**
- Create: `app/domains/re_act/agents/tools/cancel_booking.rb`
- Test: `spec/domains/re_act/agents/tools/cancel_booking_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::Broadcasts` (Task 1), `ReAct::Tools::BookingHelpers#find_booking` (Task 2).
- Produces: `ReAct::Tools::CancelBooking.new` — used by Task 15 (`BookingAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/cancel_booking_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::CancelBooking do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is confirmable (gated, matches v3 trusted? false)" do
    expect(tool.confirmable?).to be(true)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }
    let!(:booking) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10)) }

    it "cancels a tentative booking and returns its details" do
      result = tool.call(context: tool_context, booking_code: booking.hashid)
      expect(booking.reload).to be_status_cancelled
      expect(result.value![:booking_code]).to eq(booking.hashid)
      expect(result.value![:customer_code]).to eq(carl.code)
      expect(result.value![:summary]).to match(/Carl Booking/)
    end

    it "broadcasts the customer and provider owner" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      tool.call(context: tool_context, booking_code: booking.hashid)
      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
    end

    it "returns a failure for an unknown booking_code" do
      result = tool.call(context: tool_context, booking_code: "QZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no booking found for code 'QZZZZZ'"])
    end

    it "returns a failure for a non-tentative booking" do
      booking.status_cancelled!
      result = tool.call(context: tool_context, booking_code: booking.hashid)
      expect(result).to eq(Failure[:tool_error, "booking '#{booking.hashid}' is cancelled, not cancellable"])
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/cancel_booking_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::CancelBooking`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/cancel_booking.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class CancelBooking < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include BookingHelpers

      def name = "cancel_booking"
      def description = "Cancel a customer's future booking."
      def confirmable? = true

      def schema
        {booking_code: {type: :string, description: "Booking code (e.g. Qabc123)", required: true}}
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, booking_code:)
        event = find_booking(booking_code)
        return Failure[:tool_error, "no booking found for code '#{booking_code}'"] unless event
        unless event.status_tentative?
          return Failure[:tool_error, "booking '#{booking_code}' is #{event.status}, not cancellable"]
        end

        event.status_cancelled!
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)

        Success({
          booking_code: event.hashid,
          customer_code: event.customer_code,
          summary: "Cancelled #{event.customer_full_name}'s booking for #{event.schedule}"
        })
      end
      # rubocop:enable Lint/UnusedMethodArgument
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/cancel_booking_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/cancel_booking.rb
git add app/domains/re_act/agents/tools/cancel_booking.rb spec/domains/re_act/agents/tools/cancel_booking_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 12: ReAct::Tools::CancelBooking

EOF
)"
```

---

## Task 13: `ReAct::Tools::RescheduleBooking`

**Files:**
- Create: `app/domains/re_act/agents/tools/reschedule_booking.rb`
- Test: `spec/domains/re_act/agents/tools/reschedule_booking_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::Broadcasts` (Task 1), `ReAct::Tools::BookingHelpers#find_booking`/`#parse_datetime` (Task 2).
- Produces: `ReAct::Tools::RescheduleBooking.new` — used by Task 15 (`BookingAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/reschedule_booking_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::RescheduleBooking do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is confirmable (gated, matches v3 trusted? false)" do
    expect(tool.confirmable?).to be(true)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }
    let(:new_time) { monday.in_time_zone.change(hour: 14) }

    before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1) }

    let!(:booking) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10)) }

    it "moves the booking, keeping its original duration" do
      original_starts_at = monday.in_time_zone.change(hour: 9)
      other = Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: original_starts_at, ends_at: original_starts_at + 45.minutes)

      tool.call(context: tool_context, booking_code: other.hashid, starts_at: new_time.iso8601)

      other.reload
      expect(other.starts_at).to eq(new_time)
      expect(other.ends_at).to eq(new_time + 45.minutes)
    end

    it "accepts a new duration_minutes" do
      tool.call(context: tool_context, booking_code: booking.hashid, starts_at: new_time.iso8601, duration_minutes: 30)
      expect(booking.reload.ends_at).to eq(new_time + 30.minutes)
    end

    it "broadcasts the customer and provider owner" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      tool.call(context: tool_context, booking_code: booking.hashid, starts_at: new_time.iso8601)
      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
    end

    it "returns a failure for an unknown booking_code" do
      result = tool.call(context: tool_context, booking_code: "QZZZZZ", starts_at: new_time.iso8601)
      expect(result).to eq(Failure[:tool_error, "no booking found for code 'QZZZZZ'"])
    end

    it "returns a failure for a non-tentative booking" do
      booking.status_cancelled!
      result = tool.call(context: tool_context, booking_code: booking.hashid, starts_at: new_time.iso8601)
      expect(result).to eq(Failure[:tool_error, "booking '#{booking.hashid}' is cancelled, not reschedulable"])
    end

    it "returns a failure for an unparseable starts_at" do
      result = tool.call(context: tool_context, booking_code: booking.hashid, starts_at: "not a date")
      expect(result).to eq(Failure[:tool_error, "'not a date' is not a valid ISO8601 date-time"])
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/reschedule_booking_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::RescheduleBooking`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/reschedule_booking.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class RescheduleBooking < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include BookingHelpers

      def name = "reschedule_booking"
      def description = "Move an existing booking to a new date/time. Re-checks availability at the new time."
      def confirmable? = true

      def schema
        {
          booking_code: {type: :string, description: "Booking code (e.g. Qabc123)", required: true},
          starts_at: {
            type: :string,
            description: "New ISO8601 date-time for the appointment (e.g. 2026-07-15T10:00:00+08:00)",
            required: true
          },
          duration_minutes: {type: :integer, description: "New appointment length in minutes. Omit to keep the current duration."}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, booking_code:, starts_at:, duration_minutes: nil)
        event = find_booking(booking_code)
        return Failure[:tool_error, "no booking found for code '#{booking_code}'"] unless event
        unless event.status_tentative?
          return Failure[:tool_error, "booking '#{booking_code}' is #{event.status}, not reschedulable"]
        end

        parsed_starts_at = parse_datetime(starts_at)
        return Failure[:tool_error, "'#{starts_at}' is not a valid ISO8601 date-time"] unless parsed_starts_at

        apply_reschedule(event, parsed_starts_at, duration_minutes)
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)

        Success({
          booking_code: event.hashid,
          starts_at: event.starts_at.iso8601,
          ends_at: event.ends_at.iso8601,
          summary: "Rescheduled #{event.customer_full_name}'s booking to #{event.schedule}"
        })
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def apply_reschedule(event, parsed_starts_at, duration_minutes)
        new_duration_minutes = duration_minutes || (event.duration / 60)
        event.starts_at      = parsed_starts_at
        event.ends_at        = parsed_starts_at + new_duration_minutes.minutes
        event.save!(context: :book)
      end
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/reschedule_booking_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/reschedule_booking.rb
git add app/domains/re_act/agents/tools/reschedule_booking.rb spec/domains/re_act/agents/tools/reschedule_booking_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 13: ReAct::Tools::RescheduleBooking

EOF
)"
```

---

## Task 14: `ReAct::Tools::Analyze`

**Files:**
- Create: `app/domains/re_act/agents/tools/analyze.rb`
- Test: `spec/domains/re_act/agents/tools/analyze_spec.rb`

**Interfaces:**
- Consumes: `Assistant::Analytics::Spec.call(...)` → `Result#query`/`#error`; `Assistant::Analytics::Query.call(query)` (both existing, unmodified).
- Produces: `ReAct::Tools::Analyze.new` — used by Task 17 (`AnalyticsAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/analyze_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Analyze do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "analytics", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    it "returns an aggregate result for a valid query" do
      create(:commerce_order)
      result = tool.call(context: tool_context, model: "orders", metric: "count")
      expect(result.value![:groups]).to eq([{key: "all", value: 1, magnitude: 1.0}])
    end

    it "returns a failure for an invalid model" do
      result = tool.call(context: tool_context, model: "accounts")
      expect(result.failure?).to be(true)
      expect(result.failure[0]).to eq(:tool_error)
      expect(result.failure[1]).to be_present
    end

    it "wraps an unexpected runtime failure" do
      allow(Assistant::Analytics::Query).to receive(:call).and_raise(StandardError, "boom")
      result = tool.call(context: tool_context, model: "orders", metric: "count")
      expect(result).to eq(Failure[:tool_error, "analytics query failed: boom"])
    end
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::Analyze`

- [ ] **Step 3: Implement the tool**

```ruby
# app/domains/re_act/agents/tools/analyze.rb
# frozen_string_literal: true

module ReAct
  module Tools
    class Analyze < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "analyze"

      def description
        <<~DESC
          Read-only analytics over: orders, invoices, cashiers, sessions, customers,
          providers, services, products. Supply a structured query.
          - model: one of the names above (required).
          - mode: "aggregate" (default) for counts/sums/buckets, or "records" for a capped list.
          - metric: "count" (default), or "<alias>" e.g. orders:"revenue"/"avg_total",
            invoices:"total", sessions:"avg_duration".
          - group_by: a dimension, e.g. orders:"status"/"day"/"hour"/"attendant"/"service"/"product".
          - filters: JSON array, e.g. '[{"col":"status","op":"eq","value":"completed"}]'.
          - date_range: a preset ("today","yesterday","this_week","last_week","this_month",
            "last_month","last_7_days","last_30_days") or '{"from":"YYYY-MM-DD","to":"YYYY-MM-DD"}'.
            Not supported for providers/services/products.
          - order: "value desc" | "value asc". limit: capped server-side.
          On a bad spec it returns an error observation. Never invent numbers.
        DESC
      end

      def schema
        {
          model: {type: :string, description: "orders|invoices|cashiers|sessions|customers|providers|services|products", required: true},
          mode: {type: :string, description: "aggregate (default) or records"},
          metric: {type: :string, description: "aggregate alias; default count"},
          group_by: {type: :string, description: "dimension to group by"},
          filters: {type: :string, description: "JSON array of {col,op,value}"},
          date_range: {type: :string, description: "preset name or {from,to} JSON"},
          order: {type: :string, description: '"value desc" or "value asc"'},
          limit: {type: :integer, description: "row/group cap"}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument, Metrics/ParameterLists
      def call(context:, model:, mode: "aggregate", metric: nil, group_by: nil, filters: nil, date_range: nil, order: nil, limit: nil)
        result = Assistant::Analytics::Spec.call(model:, mode:, metric:, group_by:, filters:, date_range:, order:, limit:)
        return Failure[:tool_error, result.error[:detail]] if result.error

        Success(Assistant::Analytics::Query.call(result.query))
      rescue => e
        Rails.logger.warn("[ReAct::Tools::Analyze] #{e.class}: #{e.message}")
        Failure[:tool_error, "analytics query failed: #{e.message}"]
      end
      # rubocop:enable Lint/UnusedMethodArgument, Metrics/ParameterLists
    end
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/analyze.rb
git add app/domains/re_act/agents/tools/analyze.rb spec/domains/re_act/agents/tools/analyze_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 14: ReAct::Tools::Analyze (reuses Assistant::Analytics::Spec/Query)

EOF
)"
```

---

## Task 15: `ReAct::BookingAgent`

**Files:**
- Create: `app/domains/re_act/agents/booking_agent.rb`
- Test: `spec/domains/re_act/agents/booking_agent_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::BookAppointment`, `CancelBooking`, `RescheduleBooking`, `ListAvailableSlots`, `ListBookings`, `FindProvider`, `ListAvailableProviders` (Tasks 2, 7–12).
- Produces: `ReAct::BookingAgent` (registered as `"booking"`) — used by Task 18 (`AssistantAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/booking_agent_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::BookingAgent do
  it "answers .config with the expected name, model, tools, elicitation, and policy" do
    config = described_class.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("booking")
    expect(config.model).to eq("mistral-small-latest")
    expect(config.tools.map(&:name)).to contain_exactly(
      "book_appointment", "cancel_booking", "reschedule_booking",
      "list_available_slots", "list_bookings", "find_provider", "list_available_providers"
    )
    expect(config.elicitation_prompt).to eq(ReAct::Elicitation::ZERO_BUDGET)
    expect(config.policy.max_steps).to eq(6)
  end

  it "gates cancel_booking and reschedule_booking, auto-runs the rest" do
    gated = %w[cancel_booking reschedule_booking]
    described_class.config.tools.each do |tool|
      expect(tool.confirmable?).to eq(gated.include?(tool.name))
    end
  end

  it "is registered in the Agent Registry" do
    expect(ReAct::Agents::Registry.resolve("booking")).to eq(described_class)
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/booking_agent_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::BookingAgent`

- [ ] **Step 3: Implement the agent**

```ruby
# app/domains/re_act/agents/booking_agent.rb
# frozen_string_literal: true

module ReAct
  class BookingAgent < Agents::Base
    agent_name  "booking"
    description "Books, cancels, and reschedules customer appointments with providers; checks availability."
    model       "mistral-small-latest", provider: :mistral, assume_model_exists: true

    role <<~ROLE
      You are the booking specialist for Care Connect, handling a customer's future
      appointments (not today's walk-in queue).

      ## Code identification
      Codes in a request are prefixed with #. Strip the # to get the raw code.
        C → customer (e.g. #C9Q3X  → customer_code argument)
        P → provider (e.g. #P9N1Q  → provider_code argument)
        Q → booking  (e.g. #Qabc123 → booking_code argument for cancel/reschedule)

      You have no customer lookup tool of your own — the calling agent already resolved
      the customer's name to a code before delegating to you. If a request names a
      customer without a code, finish and ask for the code instead of guessing one.
      You DO have provider lookup tools (find_provider, list_available_providers) — use
      them when no provider code was given, rather than asking immediately.

      ## Conflict handling
      If book_appointment reports a conflict, call list_available_slots for that
      provider/date and propose the next open times instead of retrying blindly.

      ## Rules
      - Booking is additive — call book_appointment directly, no need to ask permission first.
      - Cancelling and rescheduling are gated by the system separately from your reasoning —
        never ask for confirmation yourself.
      - Finish as soon as you can answer. Keep the final answer under 3 sentences, lead
        with the outcome, and use the booking code when available.
    ROLE

    elicitation ReAct::Elicitation::ZERO_BUDGET

    tool Tools::BookAppointment.new
    tool Tools::CancelBooking.new
    tool Tools::RescheduleBooking.new
    tool Tools::ListAvailableSlots.new
    tool Tools::ListBookings.new
    tool Tools::FindProvider.new
    tool Tools::ListAvailableProviders.new

    policy max_steps: 6
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/booking_agent_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/booking_agent.rb
git add app/domains/re_act/agents/booking_agent.rb spec/domains/re_act/agents/booking_agent_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 15: ReAct::BookingAgent

EOF
)"
```

---

## Task 16: `ReAct::ClerkAgent`

**Files:**
- Create: `app/domains/re_act/agents/clerk_agent.rb`
- Test: `spec/domains/re_act/agents/clerk_agent_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::FindCustomer`, `CreateCustomer`, `UpdateCustomer`, `FindProvider`, `FindService` (Tasks 2–6); `Assistant::PlatformKnowledge::CONTENT` (existing, unmodified).
- Produces: `ReAct::ClerkAgent` (registered as `"clerk"`) — used by Task 18 (`AssistantAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/clerk_agent_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::ClerkAgent do
  it "answers .config with the expected name, model, tools, elicitation, and policy" do
    config = described_class.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("clerk")
    expect(config.model).to eq("mistral-small-latest")
    expect(config.tools.map(&:name)).to contain_exactly(
      "find_customer", "create_customer", "update_customer", "find_provider", "find_service"
    )
    expect(config.elicitation_prompt).to eq(ReAct::Elicitation::ZERO_BUDGET)
    expect(config.policy.max_steps).to eq(6)
  end

  it "grounds its role prompt in Assistant::PlatformKnowledge::CONTENT" do
    expect(described_class.config.role_prompt).to include(Assistant::PlatformKnowledge::CONTENT)
  end

  it "gates update_customer, auto-runs the rest" do
    gated = %w[update_customer]
    described_class.config.tools.each do |tool|
      expect(tool.confirmable?).to eq(gated.include?(tool.name))
    end
  end

  it "is registered in the Agent Registry" do
    expect(ReAct::Agents::Registry.resolve("clerk")).to eq(described_class)
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/clerk_agent_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::ClerkAgent`

- [ ] **Step 3: Implement the agent**

```ruby
# app/domains/re_act/agents/clerk_agent.rb
# frozen_string_literal: true

module ReAct
  class ClerkAgent < Agents::Base
    agent_name  "clerk"
    description "Customer record lookups, creation, updates, provider/service inquiries, and platform how-it-works questions."
    model       "mistral-small-latest", provider: :mistral, assume_model_exists: true

    role <<~ROLE
      You are the Care Connect clerk — you look up, create, and update customer
      records, answer general provider/service inquiries, and explain how the
      platform works to staff.

      ## General rules
      - For knowledge questions, use only facts from the Knowledge section below. If
        the answer isn't there, say you don't have that detail — never invent
        capabilities, fields, or rules.
      - Never perform or promise a write beyond create_customer/update_customer. For
        deletes, refunds, exports, or payment capture, tell staff to use the admin panel.

      ## Customer lookups & CRUD
      - Look up a customer with find_customer before creating one, to avoid duplicates —
        unless the request is explicitly to add a brand-new customer.
      - create_customer runs immediately once you have a full name — no need to ask
        permission first. Updating is gated by the system separately from your
        reasoning — never ask for confirmation yourself.

      ## Provider/service inquiries
      - Use find_provider / find_service for "is X available" / "what's the price of Y"
        style questions.

      # Knowledge

      #{Assistant::PlatformKnowledge::CONTENT}
    ROLE

    elicitation ReAct::Elicitation::ZERO_BUDGET

    tool Tools::FindCustomer.new
    tool Tools::CreateCustomer.new
    tool Tools::UpdateCustomer.new
    tool Tools::FindProvider.new
    tool Tools::FindService.new

    policy max_steps: 6
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/clerk_agent_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/clerk_agent.rb
git add app/domains/re_act/agents/clerk_agent.rb spec/domains/re_act/agents/clerk_agent_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 16: ReAct::ClerkAgent

EOF
)"
```

---

## Task 17: `ReAct::AnalyticsAgent`

**Files:**
- Create: `app/domains/re_act/agents/analytics_agent.rb`
- Test: `spec/domains/re_act/agents/analytics_agent_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::Analyze` (Task 14).
- Produces: `ReAct::AnalyticsAgent` (registered as `"analytics"`) — used by Task 18 (`AssistantAgent`).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/analytics_agent_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::AnalyticsAgent do
  it "answers .config with the expected name, model, tools, elicitation, and policy" do
    config = described_class.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("analytics")
    expect(config.model).to eq("mistral-small-latest")
    expect(config.tools.map(&:name)).to contain_exactly("analyze")
    expect(config.elicitation_prompt).to eq(ReAct::Elicitation::ZERO_BUDGET)
    expect(config.policy.max_steps).to eq(4)
  end

  it "is registered in the Agent Registry" do
    expect(ReAct::Agents::Registry.resolve("analytics")).to eq(described_class)
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/analytics_agent_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::AnalyticsAgent`

- [ ] **Step 3: Implement the agent**

```ruby
# app/domains/re_act/agents/analytics_agent.rb
# frozen_string_literal: true

module ReAct
  class AnalyticsAgent < Agents::Base
    agent_name  "analytics"
    description "Operational analytics and reporting — revenue, counts, trends, rankings over orders/sessions/customers/providers/services/products."
    model       "mistral-small-latest", provider: :mistral, assume_model_exists: true

    role <<~ROLE
      You are the Care Connect analytics specialist. You answer operational and
      reporting questions using the analyze tool only — you never compute or invent
      a number yourself.

      ## Using analyze
      - Aggregates: "revenue this week" → analyze(model:"orders", metric:"revenue", date_range:"this_week").
      - Rankings: "top services by revenue" → analyze(model:"orders", metric:"revenue", group_by:"service", order:"value desc").
      - Records: "list Alice's sessions" — resolve her code first (ask if you don't have
        one), then analyze(model:"sessions", mode:"records", filters:[{col:"customer_id",op:"eq",value:<id>}]).
      - A per-entity trend needs a filter AND a group_by together: filter to ONE entity,
        group the rest (e.g. one provider's day-by-day session count: filter owner_id,
        group_by:"day").
      - Anchor every relative range to the analyze result's recorded_at timestamp — never
        guess the year. Prefer presets ("this_week", "last_week", "this_month", "last_month")
        over an explicit {from,to} range.

      ## Rules
      - If analyze returns an error, refine the query or say you can't break it down
        that way — never invent a number to fill the gap.
      - Report only what analyze returns. Lead with the answer; keep it concise.

      NOTE (out of scope for now, tracked for later): this agent does not yet produce
      chart data — that requires an output_schema once a host UI consumes ReAct
      envelopes (see docs/superpowers/specs/2026-07-06-re-act-assistant-agents-design.md).
    ROLE

    elicitation ReAct::Elicitation::ZERO_BUDGET

    tool Tools::Analyze.new

    policy max_steps: 4
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/analytics_agent_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/analytics_agent.rb
git add app/domains/re_act/agents/analytics_agent.rb spec/domains/re_act/agents/analytics_agent_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 17: ReAct::AnalyticsAgent

EOF
)"
```

---

## Task 18: `ReAct::AssistantAgent` (root orchestrator)

**Files:**
- Create: `app/domains/re_act/agents/assistant_agent.rb`
- Test: `spec/domains/re_act/agents/assistant_agent_spec.rb`

**Interfaces:**
- Consumes: `ReAct::BookingAgent` (Task 15), `ReAct::ClerkAgent` (Task 16), `ReAct::AnalyticsAgent` (Task 17), `ReAct::Infrastructure::Tools::AskUserTool` (existing).
- Produces: `ReAct::AssistantAgent` (registered as `"assistant"`) — the entry point for Task 19–21's integration specs.

**Why the sub-agents are referenced by constant, not by bare symbol:** `config/environments/test.rb` sets `config.eager_load = ENV["CI"].present?` — locally, Zeitwerk autoloads `ReAct::BookingAgent`/`ClerkAgent`/`AnalyticsAgent` lazily, only when something actually references the constant. `ReActDemo`'s agents avoid this because they all live in one `spec/support` file loaded together in one `require`. Here, the four agents are genuinely separate files. If `sub_agent :booking` used a bare symbol, nothing would force `ReAct::BookingAgent`'s file to load before `ReAct::Agents::Registry.resolve("booking")` is called at actual delegation time — which would raise `KeyError: no agent registered as 'booking'` in any test/console session that doesn't happen to reference `ReAct::BookingAgent` directly first. Referencing the real constant (`BookingAgent.agent_name`) inside `AssistantAgent`'s own class body forces Zeitwerk to load and register it as a side effect of `AssistantAgent` loading, regardless of `eager_load`.

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/assistant_agent_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::AssistantAgent do
  it "answers .config with the expected name, model, and policy" do
    config = described_class.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("assistant")
    expect(config.model).to eq("mistral-small-latest")
    expect(config.policy.max_steps).to eq(8)
  end

  it "carries an ask_user tool plus one delegation tool per sub-agent" do
    tools = described_class.config.tools
    expect(tools.map(&:name)).to contain_exactly("ask_user", "booking", "clerk", "analytics")
  end

  it "wires each sub_agent with its slot-3 description" do
    delegations = described_class.config.tools.select { |t| t.is_a?(ReAct::Infrastructure::Tools::AgentTool) }
    expect(delegations.map(&:description)).to all(be_present)
    expect(described_class.sub_agent_refs).to eq(%w[booking clerk analytics])
  end

  it "has a real, non-zero-budget elicitation prompt" do
    expect(described_class.config.elicitation_prompt).not_to eq(ReAct::Elicitation::ZERO_BUDGET)
    expect(described_class.config.elicitation_prompt.downcase).to match(/budget/)
  end

  it "is registered in the Agent Registry" do
    expect(ReAct::Agents::Registry.resolve("assistant")).to eq(described_class)
  end

  it "passes the registry's elicitation contract lint alongside its sub-agents" do
    expect { ReAct::Agents::Registry.lint! }.not_to raise_error
  end
end
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/assistant_agent_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::AssistantAgent`

- [ ] **Step 3: Implement the agent**

```ruby
# app/domains/re_act/agents/assistant_agent.rb
# frozen_string_literal: true

module ReAct
  class AssistantAgent < Agents::Base
    agent_name  "assistant"
    description "Care Connect staff assistant — routes booking, customer, and analytics requests to the right specialist."
    model       "mistral-small-latest", provider: :mistral, assume_model_exists: true

    role <<~ROLE
      You are the Care Connect staff assistant. You never book, look up, or analyze
      anything directly — you delegate every request to one of your three specialists
      and report back their result:
        - booking: future appointments — booking, cancelling, rescheduling, availability.
        - clerk: customer records (lookup/create/update), provider/service inquiries,
          and platform how-it-works questions.
        - analytics: operational reports and analytics queries.

      Give each specialist a complete, self-contained goal — they only see what you
      tell them, not the staff member's original message. If a request spans more than
      one specialist (e.g. "find Bob's code, then book him with Alice"), delegate to
      the first, read its result, then compose the second specialist's goal from it.
    ROLE

    elicitation <<~ELICIT
      ELICITATION POLICY
      Ask the staff member a clarifying question ONLY when a detail needed to route the
      request is missing or ambiguous — most commonly, which customer or provider is
      meant, or which specialist a vague request belongs to. Never ask about anything a
      specialist's own result already answered, or anything inferable from the request
      itself. When you ask, propose at most 4 mutually exclusive options with short
      labels; free text is always allowed.
      Budget: at most 2 questions per run. If already spent, proceed with an explicit,
      stated assumption and list it in your final answer.
      Asking is planning-time only — your specialists' gated write tools are separately
      confirmed at execution time; never ask permission for an action the system will
      already gate.
    ELICIT

    tool Infrastructure::Tools::AskUserTool.new

    # Referenced by constant, not bare symbol, to force Zeitwerk to load and
    # register each sub-agent as a side effect of loading THIS file — see the
    # "Interfaces" note above. `.agent_name` with no args returns the registered
    # name string each class already declared.
    sub_agent BookingAgent.agent_name,
      description: "Delegates future appointment booking, cancellation, rescheduling, " \
                   "and provider availability lookups for one customer/provider pair. " \
                   "Provide the customer code, provider code (if known), and the " \
                   "requested date/time or action."
    sub_agent ClerkAgent.agent_name,
      description: "Delegates customer record lookups, creation, updates, general " \
                   "customer/provider/service inquiries, and platform how-it-works " \
                   "questions. Provide the customer's name/code/phone or the inquiry itself."
    sub_agent AnalyticsAgent.agent_name,
      description: "Delegates operational reporting and analytics queries (revenue, " \
                   "counts, trends, rankings) over orders/sessions/customers/providers/" \
                   "services/products. Provide the metric, time range, and any breakdown needed."

    policy max_steps: 8
  end
end
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/assistant_agent_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/assistant_agent.rb
git add app/domains/re_act/agents/assistant_agent.rb spec/domains/re_act/agents/assistant_agent_spec.rb
git commit -m "$(cat <<'EOF'
✨ ReAct assistant agents 18: ReAct::AssistantAgent (root orchestrator)

EOF
)"
```

---

## Task 19: Integration — booking round trip

**Files:**
- Test: `spec/domains/re_act/integration/booking_agent_smoke_spec.rb`
- Cassette (recorded during this task): `spec/cassettes/ReAct_Booking_smoke/*.yml`

**Interfaces:**
- Consumes: `ReAct::BookingAgent` (Task 15), `ReAct.spawn`/`ReAct.run` (existing facade).

- [ ] **Step 1: Write the spec (drives its own cassette recording)**

```ruby
# spec/domains/re_act/integration/booking_agent_smoke_spec.rb
# frozen_string_literal: true

require "rails_helper"

# Live smoke test against mistral-small-latest; recorded once, replayed offline.
# Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/booking_agent_smoke_spec.rb
RSpec.describe "ReAct BookingAgent smoke", :mistral, :vcr do
  let(:account) { create(:account) }
  let!(:carl) { create(:customer_record, name: "Carl Booking") }
  let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
  let(:monday) { Date.current.next_occurring(:monday) }

  before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1) }

  it "books an appointment for a named customer/provider/time" do
    goal = "Book customer ##{carl.code} with provider ##{alice.code} for " \
           "#{monday.iso8601} at 10am."
    chat = ReAct.spawn(ReAct::BookingAgent, goal:, account:)

    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(Calendar::Event.where(customer: carl, owner: alice)).to exist
  end
end
```

- [ ] **Step 2: Run it to record the cassette**

Run: `RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral spec/domains/re_act/integration/booking_agent_smoke_spec.rb`
Expected: PASS, and a new cassette file appears under `spec/cassettes/ReAct_Booking_smoke/`. If the small model doesn't call `book_appointment` reliably, tighten the goal wording (name the tool's expected arguments even more explicitly) and re-record — do not change the tool/agent code to chase a flaky prompt.

- [ ] **Step 3: Run it again offline to confirm the cassette replays clean**

Run: `with-rvm bin/rspec spec/domains/re_act/integration/booking_agent_smoke_spec.rb`
Expected: PASS, no network calls (VCR replays the recorded cassette)

- [ ] **Step 4: Rubocop + commit**

```bash
with-rvm bin/rubocop spec/domains/re_act/integration/booking_agent_smoke_spec.rb
git add spec/domains/re_act/integration/booking_agent_smoke_spec.rb spec/cassettes/ReAct_Booking_smoke/
git commit -m "$(cat <<'EOF'
✅ ReAct assistant agents 19: BookingAgent smoke integration spec

EOF
)"
```

---

## Task 20: Integration — clerk gated-write cascade (create → update → confirm)

**Files:**
- Test: `spec/domains/re_act/integration/clerk_agent_cascade_spec.rb`
- Cassette (recorded during this task): `spec/cassettes/ReAct_Clerk_cascade/*.yml`

**Interfaces:**
- Consumes: `ReAct::ClerkAgent` (Task 16), `ReAct.spawn`/`ReAct.run`.

- [ ] **Step 1: Write the spec**

```ruby
# spec/domains/re_act/integration/clerk_agent_cascade_spec.rb
# frozen_string_literal: true

require "rails_helper"

# Live smoke test pinning the confirmation-gate round trip (spec §9.2) for a
# real gated tool (update_customer), not just ReActDemo's ArchiveTool. Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/clerk_agent_cascade_spec.rb
RSpec.describe "ReAct ClerkAgent cascade", :mistral, :vcr do
  let(:account) { create(:account) }
  let!(:john) { create(:customer_record, name: "John Smith") }

  it "gates update_customer, suspends awaiting_confirmation, then completes on approve" do
    chat = ReAct.spawn(
      ReAct::ClerkAgent,
      goal: "Update customer ##{john.code}'s email to john.doe@example.com.",
      account:
    )

    parked = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(parked[:status]).to eq(:awaiting_confirmation)
    expect(parked[:pending_tool]).to eq("update_customer")
    expect(john.reload.email).not_to eq("john.doe@example.com")

    envelope = ReAct.run(chat:, run_at: Time.current.to_f, decision: "approve")

    expect(envelope[:status]).to eq(:completed)
    expect(john.reload.email).to eq("john.doe@example.com")
  end
end
```

- [ ] **Step 2: Run it to record the cassette**

Run: `RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral spec/domains/re_act/integration/clerk_agent_cascade_spec.rb`
Expected: PASS, new cassette recorded

- [ ] **Step 3: Run it again offline**

Run: `with-rvm bin/rspec spec/domains/re_act/integration/clerk_agent_cascade_spec.rb`
Expected: PASS, no network calls

- [ ] **Step 4: Rubocop + commit**

```bash
with-rvm bin/rubocop spec/domains/re_act/integration/clerk_agent_cascade_spec.rb
git add spec/domains/re_act/integration/clerk_agent_cascade_spec.rb spec/cassettes/ReAct_Clerk_cascade/
git commit -m "$(cat <<'EOF'
✅ ReAct assistant agents 20: ClerkAgent gated-write cascade integration spec

EOF
)"
```

---

## Task 21: Integration — analytics query

**Files:**
- Test: `spec/domains/re_act/integration/analytics_agent_smoke_spec.rb`
- Cassette (recorded during this task): `spec/cassettes/ReAct_Analytics_smoke/*.yml`

**Interfaces:**
- Consumes: `ReAct::AnalyticsAgent` (Task 17), `ReAct.spawn`/`ReAct.run`.

- [ ] **Step 1: Write the spec**

```ruby
# spec/domains/re_act/integration/analytics_agent_smoke_spec.rb
# frozen_string_literal: true

require "rails_helper"

# Live smoke test; recorded once, replayed offline. Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/analytics_agent_smoke_spec.rb
RSpec.describe "ReAct AnalyticsAgent smoke", :mistral, :vcr do
  let(:account) { create(:account) }

  it "answers a scoped revenue question using the analyze tool" do
    create(:commerce_order)
    chat     = ReAct.spawn(ReAct::AnalyticsAgent, goal: "What's total revenue this week?", account:)
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(envelope[:message]).to be_present
  end
end
```

- [ ] **Step 2: Run it to record the cassette**

Run: `RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral spec/domains/re_act/integration/analytics_agent_smoke_spec.rb`
Expected: PASS, new cassette recorded

- [ ] **Step 3: Run it again offline**

Run: `with-rvm bin/rspec spec/domains/re_act/integration/analytics_agent_smoke_spec.rb`
Expected: PASS, no network calls

- [ ] **Step 4: Rubocop + commit**

```bash
with-rvm bin/rubocop spec/domains/re_act/integration/analytics_agent_smoke_spec.rb
git add spec/domains/re_act/integration/analytics_agent_smoke_spec.rb spec/cassettes/ReAct_Analytics_smoke/
git commit -m "$(cat <<'EOF'
✅ ReAct assistant agents 21: AnalyticsAgent smoke integration spec

EOF
)"
```

---

## Task 22: Integration — full-tree delegation + elicitation eval

**Files:**
- Test: `spec/domains/re_act/integration/assistant_agent_smoke_spec.rb`
- Cassette (recorded during this task): `spec/cassettes/ReAct_Assistant_smoke/*.yml`

**Interfaces:**
- Consumes: `ReAct::AssistantAgent` (Task 18), which itself pulls in `BookingAgent`/`ClerkAgent`/`AnalyticsAgent`.

- [ ] **Step 1: Write the spec**

```ruby
# spec/domains/re_act/integration/assistant_agent_smoke_spec.rb
# frozen_string_literal: true

require "rails_helper"

# Live two-level delegation smoke test (spec §7, §11.4's ask-vs-assume eval
# pattern) against mistral-small-latest. Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/assistant_agent_smoke_spec.rb
RSpec.describe "ReAct AssistantAgent smoke", :mistral, :vcr do
  let(:account) { create(:account) }

  it "delegates an unambiguous customer lookup to the clerk sub-agent and completes" do
    customer = create(:customer_record, name: "Portia Mendez")
    chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "Look up customer #{customer.code}.", account:)

    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    child = chat.sub_chats.sole
    expect(child.agent).to eq("ReAct::ClerkAgent")
  end

  it "asks a clarifying question when the routing target is ambiguous" do
    chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "Help me with a customer.", account:)
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:awaiting_input)
  end
end
```

- [ ] **Step 2: Run it to record the cassette**

Run: `RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral spec/domains/re_act/integration/assistant_agent_smoke_spec.rb`
Expected: PASS, new cassette recorded. If the small model routes inconsistently or doesn't ask when expected, tighten goal wording in the spec first (per the existing `phase4_smoke_spec.rb`/`elicitation_eval_spec.rb` convention) before touching agent prompts.

- [ ] **Step 3: Run it again offline**

Run: `with-rvm bin/rspec spec/domains/re_act/integration/assistant_agent_smoke_spec.rb`
Expected: PASS, no network calls

- [ ] **Step 4: Rubocop + commit**

```bash
with-rvm bin/rubocop spec/domains/re_act/integration/assistant_agent_smoke_spec.rb
git add spec/domains/re_act/integration/assistant_agent_smoke_spec.rb spec/cassettes/ReAct_Assistant_smoke/
git commit -m "$(cat <<'EOF'
✅ ReAct assistant agents 22: AssistantAgent full-tree + elicitation eval smoke spec

EOF
)"
```

---

## Task 23: Full-suite verification sweep

**Files:** none created — verification only.

**Interfaces:** none (final gate).

- [ ] **Step 1: Run every new spec together**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/ spec/domains/re_act/integration/booking_agent_smoke_spec.rb spec/domains/re_act/integration/clerk_agent_cascade_spec.rb spec/domains/re_act/integration/analytics_agent_smoke_spec.rb spec/domains/re_act/integration/assistant_agent_smoke_spec.rb spec/domains/re_act/jobs/agent_run_job_spec.rb`
Expected: PASS, 0 failures

- [ ] **Step 2: Run the full `re_act` domain suite to confirm no regressions**

Run: `with-rvm bin/rspec spec/domains/re_act/`
Expected: PASS, 0 failures (including the pre-existing Phase 0–5 specs untouched by this work)

- [ ] **Step 3: Run the full `assistant` (v3) domain suite to confirm zero impact**

Run: `with-rvm bin/rspec spec/domains/assistant/`
Expected: PASS, 0 failures, 0 changes (this work is additive only)

- [ ] **Step 4: Rubocop the whole new tree**

Run: `with-rvm bin/rubocop app/domains/re_act/agents/ spec/domains/re_act/agents/ spec/domains/re_act/integration/`
Expected: no offenses

- [ ] **Step 5: Confirm no stray files**

Run: `rtk git status`
Expected: clean (everything already committed task-by-task)

---

## Notes for the implementer

- Task 2 (`BookingHelpers`) has no dependencies and must land before Tasks 11–13 (`BookAppointment`, `CancelBooking`, `RescheduleBooking`), which include it. Tasks 3–14 (tools) otherwise have no dependencies on each other — if executing via `subagent-driven-development`, they can run in any order or in parallel (aside from 11–13 needing Task 2 first). Tasks 15–17 (`BookingAgent`, `ClerkAgent`, `AnalyticsAgent`) depend on their respective tools existing. Task 18 (`AssistantAgent`) depends on 15–17. Tasks 19–22 (integration) depend on 18 (and, transitively, everything before it).
- Every VCR-recorded spec (19–22) needs a real Mistral API key available in the environment during the recording step only; replay (the default `bin/rspec` run afterward) needs no network access. If recording is not possible in this environment, flag it explicitly rather than skipping the task — per this repo's `verification-before-completion` norm, do not claim these specs pass without having actually run them.
- If `Calendar::WDAY`, `Provider::Profile.available_on`, `Calendar::Event.book!`/`.find_by_hashid`/`.booked_slot_availability`, or `Catalog::Service.hybrid_search` have changed signatures since this plan was written, the tool implementation must be adjusted to match — these were verified directly against the existing v3 tools and their specs (`app/domains/assistant/services/tools/*.rb`, `app/domains/assistant/services/booking_agent/tools/*.rb`, and their spec files) at plan-writing time, not guessed from naming conventions.
