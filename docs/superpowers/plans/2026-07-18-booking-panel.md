# Booking Panel Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the placeholder `Analytics` chat panel with a `Booking` panel showing a read-only, day-grouped agenda of upcoming/checked-in bookings (Month/Week/Day), color-coded per provider, fed live over the existing ActionCable pipe.

**Architecture:** Extend `Calendar::Event` with a `booking_panel` scope and a `to_string :booking` payload variant. Wire that payload into the existing per-turn buffered broadcast (`ReAct::Broadcaster` → `Assistant::ChatChannel` → `CareAppContext`) the same way `customers`/`providers`/`sessions`/`orders` already flow, plus seed it on initial connect via `BroadcastOnSubscribeJob`. On the frontend, add a `bookings` slice to `CareAppContext` and a new `BookingPanel` feature directory that filters/groups that collection client-side by the active Day/Week/Month range.

**Tech Stack:** Rails 7 (Ruby), RSpec + FactoryBot, React 19 + TypeScript/JSX, Jest + RTL, Immutable.js, dayjs, ActionCable.

## Global Constraints

- No new REST endpoint and no new ActionCable channel — reuse the existing `Assistant::ChatChannel` buffered-broadcast pipe.
- Panel is read-only: no create/edit/cancel actions from the UI.
- Visible-row scope everywhere (backend scope, frontend filter): `status == "tentative"` OR (`status == "upcoming"` AND `checkin_at` present).
- Default view on open: Week, 7-day rolling window starting today. Navigation is prev/next arrows + range label only — no "Today" button, no date picker.
- Provider color-coding via a stable hash of `pro_code`; clicking a row expands inline detail, no navigation.
- Follow `rspec-patterns` (real DB data via FactoryBot, `change` matcher for mutations, no stubbing ActiveRecord) and `jest-rtl-patterns` (RTL queries by role/text, real component renders, no CSS-class assertions) for every test in this plan.

---

### Task 1: `Calendar::Event` — `booking_panel` scope and `to_string :booking` payload

**Files:**
- Modify: `app/domains/calendar/models/event.rb`
- Modify: `spec/domains/calendar/models/event_spec.rb`

**Interfaces:**
- Produces: `Calendar::Event.booking_panel` (ActiveRecord::Relation scope), `Calendar::Event#to_string_hash_booking` (Hash, keys: `event_id`, `starts_at`, `ends_at`, `status`, `checkin_at`, `customer_full_name`, `pro_full_name`, `pro_code`, `service`). Both are consumed by Task 2 (`ReAct::Broadcaster`) and Task 4 (`BroadcastOnSubscribeJob`).

- [ ] **Step 1: Write the failing spec for `.booking_panel`**

Add to `spec/domains/calendar/models/event_spec.rb` (after the existing `#to_string_hash_chat` describe block, still inside `RSpec.describe Calendar::Event do ... end`):

```ruby
  describe ".booking_panel" do
    let(:carl) { create(:customer_record, name: "Carl Booking") }
    let(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday).in_time_zone.change(hour: 10) }

    it "includes a tentative booking" do
      event = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday)
      expect(Calendar::Event.booking_panel).to include(event)
    end

    it "includes an upcoming booking that has been checked in" do
      event = create(:calendar_event, :queued_customer, customer: carl)
      event.update!(checkin_at: Time.zone.now)
      expect(Calendar::Event.booking_panel).to include(event)
    end

    it "excludes a plain upcoming booking with no checkin_at" do
      event = create(:calendar_event, :queued_customer, customer: carl)
      expect(Calendar::Event.booking_panel).not_to include(event)
    end

    it "excludes a cancelled booking" do
      event = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday)
      event.status_cancelled!
      expect(Calendar::Event.booking_panel).not_to include(event)
    end

    it "excludes an occurred session" do
      event = create(:calendar_event, :occured_session, customer: carl)
      expect(Calendar::Event.booking_panel).not_to include(event)
    end
  end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/calendar/models/event_spec.rb -e ".booking_panel"`
Expected: FAIL with `NoMethodError: undefined method 'booking_panel'`

- [ ] **Step 3: Add the scope**

In `app/domains/calendar/models/event.rb`, add immediately after the `scope :with_statuses, ->(values) { where(status: values.map { |sym| statuses.fetch(sym) }) }` line (line 239):

```ruby

    # Bookings the Booking panel shows: not-yet-arrived tentative bookings,
    # and arrived-but-not-yet-started ones (checked in via CheckInBooking but
    # not yet picked up by SessionAgent). Excludes plain walk-in queue entries
    # (status: :upcoming with no checkin_at — never booked).
    scope :booking_panel,
      lambda {
        status_tentative.or(status_upcoming.where.not(checkin_at: nil))
      }
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/calendar/models/event_spec.rb -e ".booking_panel"`
Expected: PASS (5 examples)

- [ ] **Step 5: Write the failing spec for `#to_string_hash_booking`**

Add to the same file, alongside the `.booking_panel` describe block:

```ruby
  describe "#to_string_hash_booking" do
    subject(:hash) { event.to_string_hash_booking }

    let(:carl) { create(:customer_record, name: "Carl Booking") }
    let(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:starts_at) { Date.current.next_occurring(:monday).in_time_zone.change(hour: 10) }
    let(:event) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: starts_at) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
    end

    it "includes raw scheduling and identity keys" do
      expect(hash.keys).to include(
        "event_id", "starts_at", "ends_at", "status", "customer_full_name", "pro_full_name", "pro_code", "service"
      )
    end

    it "reports the raw enum status, not a human label" do
      expect(hash["status"]).to eq("tentative")
    end

    it "reports the provider's code and name" do
      expect(hash["pro_code"]).to eq(alice.code)
      expect(hash["pro_full_name"]).to eq("Alice Cruz")
    end

    it "omits checkin_at when absent" do
      expect(hash.keys).not_to include("checkin_at")
    end

    it "includes checkin_at once the booking is checked in" do
      event.update!(status: :upcoming, checkin_at: Time.zone.now)
      expect(event.to_string_hash_booking["checkin_at"]).to eq(event.checkin_at)
    end
  end
```

- [ ] **Step 6: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/calendar/models/event_spec.rb -e "#to_string_hash_booking"`
Expected: FAIL with `NoMethodError: undefined method 'to_string_hash_booking'`

- [ ] **Step 7: Add the `to_string :booking` declaration**

In `app/domains/calendar/models/event.rb`, add immediately after the closing of the `to_string :chat` block (after line 69, before the `embedding_attributes(...)` call on line 71):

```ruby

    to_string :booking,
      locale: false,
      attributes: [
        :event_id,
        :starts_at,
        :ends_at,
        :status,
        :checkin_at,
        :customer_full_name,
        :pro_full_name,
        :pro_code,
        :service
      ]
```

- [ ] **Step 8: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/calendar/models/event_spec.rb`
Expected: PASS (all examples in the file, including the pre-existing `#to_string_hash_chat` ones)

- [ ] **Step 9: Rubocop and commit**

Run: `with-rvm bundle exec rubocop app/domains/calendar/models/event.rb spec/domains/calendar/models/event_spec.rb`
Fix any offenses, then:

```bash
git add app/domains/calendar/models/event.rb spec/domains/calendar/models/event_spec.rb
git commit -m "✨ Add Calendar::Event.booking_panel scope and to_string :booking payload"
```

---

### Task 2: `ReAct::Broadcaster` and `ReAct::Tools::Broadcasts` — `bookings` buffer

**Files:**
- Modify: `app/domains/re_act/models/broadcaster.rb`
- Modify: `app/domains/re_act/agents/tools/broadcasts.rb`
- Modify: `spec/domains/re_act/models/broadcaster_spec.rb`
- Modify: `spec/domains/re_act/agents/tools/broadcasts_spec.rb`

**Interfaces:**
- Consumes: `Calendar::Event#to_string_hash_booking` (Task 1).
- Produces: `ReAct::Broadcaster.bookings` (Array buffer, mirrors `.customers`), `ReAct::Tools::Broadcasts#broadcast_booking(event)`. Consumed by Task 3 (the four booking tools).

- [ ] **Step 1: Write the failing spec for the broadcaster**

Add to `spec/domains/re_act/models/broadcaster_spec.rb`, inside the `describe ".push"` block, alongside the existing `it "broadcasts the touched records..."` example:

```ruby
    it "includes bookings in the broadcast payload" do
      described_class.bookings << Calendar::Event.book!(
        customer: create(:customer_record),
        provider: create(:provider_profile),
        starts_at: Date.current.next_occurring(:monday).in_time_zone.change(hour: 10)
      )

      expect { described_class.push }
        .to have_broadcasted_to(Organization.current)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including("bookings"))
    end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/models/broadcaster_spec.rb`
Expected: FAIL with `NoMethodError: undefined method 'bookings' for ReAct::Broadcaster`

- [ ] **Step 3: Add the `bookings` attribute and wire it into `build_json`**

In `app/domains/re_act/models/broadcaster.rb`, change:

```ruby
    attribute :customers, default: []
    attribute :providers, default: []
    attribute :sessions, default: []
    attribute :orders, default: []

    def push
      broadcast(
        build_json(
          orders.select(&:persisted?),
          customers.select(&:persisted?),
          providers.select(&:persisted?),
          sessions.select(&:persisted?)
        )
      )
    ensure
      reset
    end

    private

    def build_json(persisted_orders, persisted_customers, persisted_providers, persisted_sessions)
      Jbuilder.new do |json|
        if persisted_orders.any?
          json.orders persisted_orders.map(&:to_string_hash_chat)
          json.cashier Commerce::Cashier.current_for(Current.account)&.to_string_hash_chat
        end

        json.customers persisted_customers.map(&:to_string_hash_chat) if persisted_customers.any?

        json.providers Provider.available_today.map(&:to_string_hash_chat) if persisted_providers.any?

        json.sessions persisted_sessions.map(&:to_string_hash_chat) if persisted_sessions.any?
      end.attributes!.with_indifferent_access
    end
```

to:

```ruby
    attribute :customers, default: []
    attribute :providers, default: []
    attribute :sessions, default: []
    attribute :orders, default: []
    attribute :bookings, default: []

    def push
      broadcast(
        build_json(
          orders.select(&:persisted?),
          customers.select(&:persisted?),
          providers.select(&:persisted?),
          sessions.select(&:persisted?),
          bookings.select(&:persisted?)
        )
      )
    ensure
      reset
    end

    private

    def build_json(persisted_orders, persisted_customers, persisted_providers, persisted_sessions, persisted_bookings)
      Jbuilder.new do |json|
        if persisted_orders.any?
          json.orders persisted_orders.map(&:to_string_hash_chat)
          json.cashier Commerce::Cashier.current_for(Current.account)&.to_string_hash_chat
        end

        json.customers persisted_customers.map(&:to_string_hash_chat) if persisted_customers.any?

        json.providers Provider.available_today.map(&:to_string_hash_chat) if persisted_providers.any?

        json.sessions persisted_sessions.map(&:to_string_hash_chat) if persisted_sessions.any?

        json.bookings persisted_bookings.map(&:to_string_hash_booking) if persisted_bookings.any?
      end.attributes!.with_indifferent_access
    end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/models/broadcaster_spec.rb`
Expected: PASS (all examples)

- [ ] **Step 5: Write the failing spec for `#broadcast_booking`**

Add to `spec/domains/re_act/agents/tools/broadcasts_spec.rb`, after the `#broadcast_provider` describe block:

```ruby
  describe "#broadcast_booking" do
    it "appends the event to ReAct::Broadcaster.bookings" do
      event = Calendar::Event.book!(
        customer: create(:customer_record),
        provider: create(:provider_profile),
        starts_at: Date.current.next_occurring(:monday).in_time_zone.change(hour: 10)
      )
      tool.broadcast_booking(event)
      expect(ReAct::Broadcaster.bookings).to include(event)
    end

    it "does not append the same booking twice" do
      event = Calendar::Event.book!(
        customer: create(:customer_record),
        provider: create(:provider_profile),
        starts_at: Date.current.next_occurring(:monday).in_time_zone.change(hour: 10)
      )
      2.times { tool.broadcast_booking(event) }
      expect(ReAct::Broadcaster.bookings.count(event)).to eq(1)
    end
  end
```

- [ ] **Step 6: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/broadcasts_spec.rb`
Expected: FAIL with `NoMethodError: undefined method 'broadcast_booking'`

- [ ] **Step 7: Add `#broadcast_booking`**

In `app/domains/re_act/agents/tools/broadcasts.rb`, add after the `broadcast_order` method (before the final `end`s):

```ruby

      def broadcast_booking(event)
        return if event.in?(Broadcaster.bookings)

        Broadcaster.bookings << event
      end
```

- [ ] **Step 8: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/broadcasts_spec.rb`
Expected: PASS (all examples)

- [ ] **Step 9: Rubocop and commit**

Run: `with-rvm bundle exec rubocop app/domains/re_act/models/broadcaster.rb app/domains/re_act/agents/tools/broadcasts.rb spec/domains/re_act/models/broadcaster_spec.rb spec/domains/re_act/agents/tools/broadcasts_spec.rb`
Fix any offenses, then:

```bash
git add app/domains/re_act/models/broadcaster.rb app/domains/re_act/agents/tools/broadcasts.rb spec/domains/re_act/models/broadcaster_spec.rb spec/domains/re_act/agents/tools/broadcasts_spec.rb
git commit -m "✨ Add bookings buffer to ReAct::Broadcaster and Tools::Broadcasts"
```

---

### Task 3: Wire `broadcast_booking` into the four booking tools

**Files:**
- Modify: `app/domains/re_act/agents/tools/book_appointment.rb`
- Modify: `app/domains/re_act/agents/tools/cancel_booking.rb`
- Modify: `app/domains/re_act/agents/tools/reschedule_booking.rb`
- Modify: `app/domains/re_act/agents/tools/check_in_booking.rb`
- Modify: `spec/domains/re_act/agents/tools/book_appointment_spec.rb`
- Modify: `spec/domains/re_act/agents/tools/cancel_booking_spec.rb`
- Modify: `spec/domains/re_act/agents/tools/reschedule_booking_spec.rb`
- Modify: `spec/domains/re_act/agents/tools/check_in_booking_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::Broadcasts#broadcast_booking(event)` (Task 2).

- [ ] **Step 1: Write the failing spec for `BookAppointment`**

Read `spec/domains/re_act/agents/tools/book_appointment_spec.rb` first to find its `#call` describe block and match its existing style (it mirrors `cancel_booking_spec.rb`, read in this plan's research). Add a new example inside that block:

```ruby
    it "broadcasts the booking" do
      allow(tool).to receive(:broadcast_booking)
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: monday.iso8601)
      expect(tool).to have_received(:broadcast_booking).with(an_instance_of(Calendar::Event))
    end
```

Adjust the local variable names (`carl`, `alice`, `monday` or equivalent) to match whatever the existing `#call` block already defines — do not introduce new `let`s if equivalents exist.

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/book_appointment_spec.rb`
Expected: FAIL — `broadcast_booking` never received

- [ ] **Step 3: Add the call in `book_appointment.rb`**

In `app/domains/re_act/agents/tools/book_appointment.rb`, change:

```ruby
        broadcast_customer(customer)
        broadcast_provider(provider)

        Success(
```

to:

```ruby
        broadcast_customer(customer)
        broadcast_provider(provider)
        broadcast_booking(event)

        Success(
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/book_appointment_spec.rb`
Expected: PASS (all examples)

- [ ] **Step 5: Write the failing spec for `CancelBooking`**

In `spec/domains/re_act/agents/tools/cancel_booking_spec.rb`, change the existing `it "broadcasts the customer and provider owner"` example:

```ruby
    it "broadcasts the customer and provider owner" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      tool.call(context: tool_context, booking_code: booking.hashid)
      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
    end
```

to:

```ruby
    it "broadcasts the customer, provider owner, and booking" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      allow(tool).to receive(:broadcast_booking)
      tool.call(context: tool_context, booking_code: booking.hashid)
      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
      expect(tool).to have_received(:broadcast_booking).with(booking)
    end
```

- [ ] **Step 6: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/cancel_booking_spec.rb`
Expected: FAIL — `broadcast_booking` never received

- [ ] **Step 7: Add the call in `cancel_booking.rb`**

In `app/domains/re_act/agents/tools/cancel_booking.rb`, change:

```ruby
        event.status_cancelled!
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)

        Success(
```

to:

```ruby
        event.status_cancelled!
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)
        broadcast_booking(event)

        Success(
```

- [ ] **Step 8: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/cancel_booking_spec.rb`
Expected: PASS (all examples)

- [ ] **Step 9: Write the failing spec for `RescheduleBooking`**

Read `spec/domains/re_act/agents/tools/reschedule_booking_spec.rb` first to match its `#call` block's existing `let`s and broadcast-assertion style (same shape as `cancel_booking_spec.rb`). Add or extend its broadcast example to also assert:

```ruby
      expect(tool).to have_received(:broadcast_booking).with(booking)
```

with a corresponding `allow(tool).to receive(:broadcast_booking)` added alongside the existing `allow`s in that example, and rename the example description to mention "and booking".

- [ ] **Step 10: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/reschedule_booking_spec.rb`
Expected: FAIL — `broadcast_booking` never received

- [ ] **Step 11: Add the call in `reschedule_booking.rb`**

In `app/domains/re_act/agents/tools/reschedule_booking.rb`, change:

```ruby
        apply_reschedule(event, parsed_starts_at, duration_minutes)
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)

        Success(
```

to:

```ruby
        apply_reschedule(event, parsed_starts_at, duration_minutes)
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)
        broadcast_booking(event)

        Success(
```

- [ ] **Step 12: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/reschedule_booking_spec.rb`
Expected: PASS (all examples)

- [ ] **Step 13: Write the failing spec for `CheckInBooking`**

In `spec/domains/re_act/agents/tools/check_in_booking_spec.rb`, change the existing `it "broadcasts the customer, provider, and session"` example:

```ruby
    it "broadcasts the customer, provider, and session" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      allow(tool).to receive(:broadcast_session)

      tool.call(context: tool_context, booking_code: booking.hashid)

      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
      expect(tool).to have_received(:broadcast_session).with(booking)
    end
```

to:

```ruby
    it "broadcasts the customer, provider, session, and booking" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      allow(tool).to receive(:broadcast_session)
      allow(tool).to receive(:broadcast_booking)

      tool.call(context: tool_context, booking_code: booking.hashid)

      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
      expect(tool).to have_received(:broadcast_session).with(booking)
      expect(tool).to have_received(:broadcast_booking).with(booking)
    end
```

- [ ] **Step 14: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/check_in_booking_spec.rb`
Expected: FAIL — `broadcast_booking` never received

- [ ] **Step 15: Add the call in `check_in_booking.rb`**

In `app/domains/re_act/agents/tools/check_in_booking.rb`, change:

```ruby
        event.update!(status: :upcoming, checkin_at: Time.zone.now)
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)
        broadcast_session(event)

        Success(
```

to:

```ruby
        event.update!(status: :upcoming, checkin_at: Time.zone.now)
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)
        broadcast_session(event)
        broadcast_booking(event)

        Success(
```

- [ ] **Step 16: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/check_in_booking_spec.rb`
Expected: PASS (all examples)

- [ ] **Step 17: Run the full tool suite, rubocop, and commit**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/book_appointment_spec.rb spec/domains/re_act/agents/tools/cancel_booking_spec.rb spec/domains/re_act/agents/tools/reschedule_booking_spec.rb spec/domains/re_act/agents/tools/check_in_booking_spec.rb`
Expected: PASS (all examples)

Run: `with-rvm bundle exec rubocop app/domains/re_act/agents/tools/book_appointment.rb app/domains/re_act/agents/tools/cancel_booking.rb app/domains/re_act/agents/tools/reschedule_booking.rb app/domains/re_act/agents/tools/check_in_booking.rb spec/domains/re_act/agents/tools/book_appointment_spec.rb spec/domains/re_act/agents/tools/cancel_booking_spec.rb spec/domains/re_act/agents/tools/reschedule_booking_spec.rb spec/domains/re_act/agents/tools/check_in_booking_spec.rb`
Fix any offenses, then:

```bash
git add app/domains/re_act/agents/tools/book_appointment.rb app/domains/re_act/agents/tools/cancel_booking.rb app/domains/re_act/agents/tools/reschedule_booking.rb app/domains/re_act/agents/tools/check_in_booking.rb spec/domains/re_act/agents/tools/book_appointment_spec.rb spec/domains/re_act/agents/tools/cancel_booking_spec.rb spec/domains/re_act/agents/tools/reschedule_booking_spec.rb spec/domains/re_act/agents/tools/check_in_booking_spec.rb
git commit -m "✨ Broadcast booking updates from book/cancel/reschedule/check-in tools"
```

---

### Task 4: `BroadcastOnSubscribeJob` — seed bookings on connect

**Files:**
- Modify: `app/domains/assistant/jobs/broadcast_on_subscribe_job.rb`
- Modify: `spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb`

**Interfaces:**
- Consumes: `Calendar::Event.booking_panel`, `#to_string_hash_booking` (Task 1).

- [ ] **Step 1: Write the failing spec**

Add to `spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb`, after the `#careapp_context — orders` describe block:

```ruby
    describe "#careapp_context — bookings" do
      let!(:carl) { create(:customer_record, name: "Carl Booking") }
      let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
      let!(:tentative) do
        Calendar::Event.book!(
          customer: carl,
          provider: alice,
          starts_at: Date.current.next_occurring(:monday).in_time_zone.change(hour: 10)
        )
      end

      it "includes tentative bookings" do
        payload = capture_broadcast
        ids = payload[:bookings].pluck("event_id")
        expect(ids).to include(tentative.hashid)
      end

      it "includes id and provider info for each booking entry" do
        payload = capture_broadcast
        entry = payload[:bookings].find { |b| b["event_id"] == tentative.hashid }
        expect(entry).to include("event_id" => tentative.hashid, "pro_code" => alice.code)
      end

      it "excludes a plain upcoming walk-in with no checkin_at" do
        create(:calendar_event, :queued_customer, customer: create(:customer_record))
        payload = capture_broadcast
        expect(payload[:bookings].size).to eq(1)
      end

      it "excludes bookings more than 90 days out" do
        far_future = create(
          :calendar_event, :tentative_booking,
          customer: create(:customer_record), booked_date: 91.days.from_now
        )
        payload = capture_broadcast
        ids = payload[:bookings].pluck("event_id")
        expect(ids).not_to include(far_future.hashid)
      end

      it "broadcasts an empty bookings list when there are none" do
        Calendar::Event.delete_all
        payload = capture_broadcast
        expect(payload[:bookings]).to be_empty
      end
    end
```

Also add `:bookings` to the existing "broadcasts a payload with all expected top-level keys" assertion:

```ruby
      it "broadcasts a payload with all expected top-level keys" do
        payload = capture_broadcast
        expect(payload).to include(
          :catalog_products, :catalog_services, :providers, :customers, :orders, :bookings
        )
      end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb`
Expected: FAIL — `payload[:bookings]` is `nil`

- [ ] **Step 3: Add the `json.bookings` line**

In `app/domains/assistant/jobs/broadcast_on_subscribe_job.rb`, change:

```ruby
        json.orders Commerce.query_orders_today.map(&:to_string_hash_chat)
        json.currency Organization.current&.currency
```

to:

```ruby
        json.orders Commerce.query_orders_today.map(&:to_string_hash_chat)
        json.bookings Calendar::Event.booking_panel.where(starts_at: ..90.days.from_now).map(&:to_string_hash_booking)
        json.currency Organization.current&.currency
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb`
Expected: PASS (all examples)

- [ ] **Step 5: Rubocop and commit**

Run: `with-rvm bundle exec rubocop app/domains/assistant/jobs/broadcast_on_subscribe_job.rb spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb`
Fix any offenses, then:

```bash
git add app/domains/assistant/jobs/broadcast_on_subscribe_job.rb spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb
git commit -m "✨ Seed bookings on chat channel subscribe"
```

---

### Task 5: `CareAppContext` — `bookings` state slice

**Files:**
- Modify: `app/frontend/features/Chat/CareAppContext.jsx`
- Modify: `app/frontend/features/Chat/__tests__/CareAppContext.test.jsx`

**Interfaces:**
- Produces: `useCareApp().bookings` (Immutable `List`), `useCareApp().setBookings` (function). Consumed by Task 8 (`BookingPanel`) and Task 9 (`RightRail`).

- [ ] **Step 1: Write the failing tests**

Add to `app/frontend/features/Chat/__tests__/CareAppContext.test.jsx`, inside the `describe("CareAppProvider / useCareApp", ...)` block, alongside the existing "provides initial empty Immutable Lists..." test:

```jsx
  it("provides an initial empty Immutable List for bookings", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    expect(List.isList(result.current.bookings)).toBe(true);
    expect(result.current.bookings.size).toBe(0);
  });

  it("exposes a setter for bookings", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    expect(typeof result.current.setBookings).toBe("function");
  });

  it("updates bookings when setBookings is called", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    const newBookings = new List([{ event_id: "Q1", status: "tentative" }]);

    act(() => {
      result.current.setBookings(newBookings);
    });

    expect(result.current.bookings.size).toBe(1);
  });
```

And add a new test inside `describe("CareAppProvider received()", ...)`:

```jsx
  it("merges bookings from a received broadcast", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper: CareAppProvider });

    act(() =>
      handler().received({ bookings: [{ event_id: "Q1", status: "tentative" }] }),
    );

    expect(result.current.bookings.size).toBe(1);
    expect(result.current.bookings.get(0).event_id).toBe("Q1");
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/__tests__/CareAppContext.test.jsx`
Expected: FAIL — `bookings`/`setBookings` undefined

- [ ] **Step 3: Add the `bookings` state slice**

In `app/frontend/features/Chat/CareAppContext.jsx`, change:

```jsx
  const [customers, setCustomers] = useState(new List([]));
  const [providers, setProviders] = useState(new List([]));
```

to:

```jsx
  const [customers, setCustomers] = useState(new List([]));
  const [providers, setProviders] = useState(new List([]));
  const [bookings, setBookings] = useState(new List([]));
```

Then, in the `received(data)` handler, change:

```jsx
      if ("customers" in data) setCustomers(updateCollection(data.customers));
      if ("sessions" in data) setSessions(updateCollection(data.sessions));
```

to:

```jsx
      if ("customers" in data) setCustomers(updateCollection(data.customers));
      if ("sessions" in data) setSessions(updateCollection(data.sessions));
      if ("bookings" in data) setBookings(updateCollection(data.bookings));
```

Then, in the context value object, change:

```jsx
        customers,
        setCustomers,
        providers,
        setProviders,
```

to:

```jsx
        customers,
        setCustomers,
        providers,
        setProviders,
        bookings,
        setBookings,
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/__tests__/CareAppContext.test.jsx`
Expected: PASS (all tests)

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/CareAppContext.jsx app/frontend/features/Chat/__tests__/CareAppContext.test.jsx
git commit -m "✨ Add bookings state slice to CareAppContext"
```

---

### Task 6: `BookingPanel/dateRange.js` — pure date-range utilities

**Files:**
- Create: `app/frontend/features/Chat/BookingPanel/dateRange.js`
- Create: `app/frontend/features/Chat/BookingPanel/__tests__/dateRange.test.js`

**Interfaces:**
- Produces:
  - `getRange(viewMode: "day"|"week"|"month", currentDate: Date) => [dayjs, dayjs]` — inclusive start/end of the active range.
  - `formatRangeLabel(viewMode, currentDate) => string`
  - `shiftDate(currentDate: Date, viewMode, direction: 1|-1) => Date`
  - `isBookingVisible(booking: {status: string, checkin_at?: string}) => boolean`
  Consumed by Task 7 (`BookingAgenda`), Task 8 (`BookingPanel/index.jsx`), and Task 9 (`RightRail`).

- [ ] **Step 1: Write the failing tests**

Create `app/frontend/features/Chat/BookingPanel/__tests__/dateRange.test.js`:

```js
import dayjs from "dayjs";
import { getRange, formatRangeLabel, shiftDate, isBookingVisible } from "../dateRange";

describe("getRange", () => {
  it("returns a 7-day rolling window starting on currentDate for week view", () => {
    const [start, end] = getRange("week", new Date("2026-07-18T00:00:00"));
    expect(start.format("YYYY-MM-DD")).toBe("2026-07-18");
    expect(end.format("YYYY-MM-DD")).toBe("2026-07-24");
  });

  it("returns just the current day for day view", () => {
    const [start, end] = getRange("day", new Date("2026-07-18T00:00:00"));
    expect(start.format("YYYY-MM-DD")).toBe("2026-07-18");
    expect(end.format("YYYY-MM-DD")).toBe("2026-07-18");
  });

  it("returns the full calendar month for month view", () => {
    const [start, end] = getRange("month", new Date("2026-07-18T00:00:00"));
    expect(start.format("YYYY-MM-DD")).toBe("2026-07-01");
    expect(end.format("YYYY-MM-DD")).toBe("2026-07-31");
  });
});

describe("formatRangeLabel", () => {
  it("formats a week range as a date span", () => {
    expect(formatRangeLabel("week", new Date("2026-07-18T00:00:00"))).toBe("Jul 18 – Jul 24");
  });

  it("formats a day range as a full weekday date", () => {
    expect(formatRangeLabel("day", new Date("2026-07-18T00:00:00"))).toBe("Saturday, Jul 18");
  });

  it("formats a month range as month and year", () => {
    expect(formatRangeLabel("month", new Date("2026-07-18T00:00:00"))).toBe("July 2026");
  });
});

describe("shiftDate", () => {
  it("moves forward one day in day view", () => {
    const next = shiftDate(new Date("2026-07-18T00:00:00"), "day", 1);
    expect(dayjs(next).format("YYYY-MM-DD")).toBe("2026-07-19");
  });

  it("moves back one day in day view", () => {
    const prev = shiftDate(new Date("2026-07-18T00:00:00"), "day", -1);
    expect(dayjs(prev).format("YYYY-MM-DD")).toBe("2026-07-17");
  });

  it("moves forward 7 days in week view", () => {
    const next = shiftDate(new Date("2026-07-18T00:00:00"), "week", 1);
    expect(dayjs(next).format("YYYY-MM-DD")).toBe("2026-07-25");
  });

  it("moves forward one month in month view", () => {
    const next = shiftDate(new Date("2026-07-18T00:00:00"), "month", 1);
    expect(dayjs(next).format("YYYY-MM")).toBe("2026-08");
  });
});

describe("isBookingVisible", () => {
  it("is true for a tentative booking", () => {
    expect(isBookingVisible({ status: "tentative" })).toBe(true);
  });

  it("is true for an upcoming booking with checkin_at", () => {
    expect(isBookingVisible({ status: "upcoming", checkin_at: "2026-07-18T09:00:00Z" })).toBe(true);
  });

  it("is false for a plain upcoming booking with no checkin_at", () => {
    expect(isBookingVisible({ status: "upcoming" })).toBe(false);
  });

  it("is false for a cancelled booking", () => {
    expect(isBookingVisible({ status: "cancelled" })).toBe(false);
  });
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/BookingPanel/__tests__/dateRange.test.js`
Expected: FAIL — module `../dateRange` not found

- [ ] **Step 3: Implement `dateRange.js`**

Create `app/frontend/features/Chat/BookingPanel/dateRange.js`:

```js
import dayjs from "dayjs";

export function getRange(viewMode, currentDate) {
  const d = dayjs(currentDate);
  if (viewMode === "day") return [d.startOf("day"), d.endOf("day")];
  if (viewMode === "month") return [d.startOf("month"), d.endOf("month")];
  return [d.startOf("day"), d.add(6, "day").endOf("day")];
}

export function formatRangeLabel(viewMode, currentDate) {
  const [start, end] = getRange(viewMode, currentDate);
  if (viewMode === "day") return start.format("dddd, MMM D");
  if (viewMode === "month") return start.format("MMMM YYYY");
  return `${start.format("MMM D")} – ${end.format("MMM D")}`;
}

export function shiftDate(currentDate, viewMode, direction) {
  const d = dayjs(currentDate);
  if (viewMode === "day") return d.add(direction, "day").toDate();
  if (viewMode === "month") return d.add(direction, "month").toDate();
  return d.add(direction * 7, "day").toDate();
}

export function isBookingVisible(booking) {
  return booking.status === "tentative" || (booking.status === "upcoming" && !!booking.checkin_at);
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/BookingPanel/__tests__/dateRange.test.js`
Expected: PASS (all tests)

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/BookingPanel/dateRange.js app/frontend/features/Chat/BookingPanel/__tests__/dateRange.test.js
git commit -m "✨ Add BookingPanel date-range utilities"
```

---

### Task 7: `BookingPanel/AgendaRow` — single booking row with color coding and expansion

**Files:**
- Create: `app/frontend/features/Chat/BookingPanel/AgendaRow.jsx`
- Create: `app/frontend/features/Chat/BookingPanel/__tests__/AgendaRow.test.jsx`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `AgendaRow({ booking })` (React component), `colorForProvider(proCode: string|null|undefined) => string` (hex color). Consumed by Task 8 (`BookingAgenda`).
- `booking` shape consumed: `{ event_id, starts_at, ends_at, status, checkin_at?, customer_full_name, pro_full_name, pro_code, service }`.

- [ ] **Step 1: Write the failing tests**

Create `app/frontend/features/Chat/BookingPanel/__tests__/AgendaRow.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { AgendaRow, colorForProvider } from "../AgendaRow";

const booking = {
  event_id: "Qabc123",
  starts_at: "2026-07-18T14:00:00+08:00",
  ends_at: "2026-07-18T15:00:00+08:00",
  status: "tentative",
  customer_full_name: "Jane Doe",
  pro_full_name: "Alice Cruz",
  pro_code: "PABC1",
  service: "Haircut",
};

describe("AgendaRow", () => {
  it("shows the customer name and start time", () => {
    render(<AgendaRow booking={booking} />);
    expect(screen.getByText("Jane Doe")).toBeInTheDocument();
    expect(screen.getByText("2:00 PM")).toBeInTheDocument();
  });

  it("does not show provider detail until expanded", () => {
    render(<AgendaRow booking={booking} />);
    expect(screen.queryByText("Alice Cruz")).not.toBeInTheDocument();
  });

  it("expands to show provider, service, and duration on click", async () => {
    const user = userEvent.setup();
    render(<AgendaRow booking={booking} />);
    await user.click(screen.getByRole("button"));
    expect(screen.getByText("Alice Cruz")).toBeInTheDocument();
    expect(screen.getByText("Haircut")).toBeInTheDocument();
    expect(screen.getByText(/60 min/)).toBeInTheDocument();
    expect(screen.getByText(/Qabc123/)).toBeInTheDocument();
  });

  it("collapses again on a second click", async () => {
    const user = userEvent.setup();
    render(<AgendaRow booking={booking} />);
    const button = screen.getByRole("button");
    await user.click(button);
    await user.click(button);
    expect(screen.queryByText("Alice Cruz")).not.toBeInTheDocument();
  });
});

describe("colorForProvider", () => {
  it("returns a stable color for the same provider code", () => {
    expect(colorForProvider("PABC1")).toBe(colorForProvider("PABC1"));
  });

  it("returns a fallback color when no provider code is given", () => {
    expect(colorForProvider(null)).toBe("#a1a1aa");
  });
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/BookingPanel/__tests__/AgendaRow.test.jsx`
Expected: FAIL — module `../AgendaRow` not found

- [ ] **Step 3: Implement `AgendaRow.jsx`**

Create `app/frontend/features/Chat/BookingPanel/AgendaRow.jsx`:

```jsx
import { useState } from "react";
import dayjs from "dayjs";

const PALETTE = ["#6ee7b7", "#93c5fd", "#fca5a5", "#fcd34d", "#c4b5fd", "#67e8f9"];
const FALLBACK_COLOR = "#a1a1aa";

export function colorForProvider(proCode) {
  if (!proCode) return FALLBACK_COLOR;
  let hash = 0;
  for (let i = 0; i < proCode.length; i += 1) {
    hash = (hash * 31 + proCode.charCodeAt(i)) >>> 0;
  }
  return PALETTE[hash % PALETTE.length];
}

export function AgendaRow({ booking }) {
  const [expanded, setExpanded] = useState(false);
  const durationMinutes = Math.round(
    (new Date(booking.ends_at).getTime() - new Date(booking.starts_at).getTime()) / 60000,
  );

  return (
    <button
      type="button"
      onClick={() => setExpanded((v) => !v)}
      aria-expanded={expanded}
      className="flex w-full flex-col gap-1 border-b px-4 py-2 text-left last:border-0"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      <div className="flex items-center gap-2 text-sm">
        <span
          className="size-2 flex-shrink-0 rounded-full"
          style={{ background: colorForProvider(booking.pro_code) }}
          aria-hidden="true"
        />
        <span className="w-16 flex-shrink-0 text-zinc-500 dark:text-zinc-400">
          {dayjs(booking.starts_at).format("h:mm A")}
        </span>
        <span className="truncate font-medium text-zinc-800 dark:text-zinc-100">
          {booking.customer_full_name}
        </span>
      </div>
      {expanded && (
        <div className="pl-8 text-xs text-zinc-500 dark:text-zinc-400">
          <div>{booking.pro_full_name}</div>
          <div>{booking.service}</div>
          <div>{durationMinutes} min · #{booking.event_id}</div>
        </div>
      )}
    </button>
  );
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/BookingPanel/__tests__/AgendaRow.test.jsx`
Expected: PASS (all tests)

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/BookingPanel/AgendaRow.jsx app/frontend/features/Chat/BookingPanel/__tests__/AgendaRow.test.jsx
git commit -m "✨ Add BookingPanel AgendaRow component"
```

---

### Task 8: `BookingPanel/BookingAgenda` — grouped, filtered, day-by-day list

**Files:**
- Create: `app/frontend/features/Chat/BookingPanel/BookingAgenda.jsx`
- Create: `app/frontend/features/Chat/BookingPanel/__tests__/BookingAgenda.test.jsx`

**Interfaces:**
- Consumes: `getRange`, `isBookingVisible` from `./dateRange` (Task 6); `AgendaRow` from `./AgendaRow` (Task 7).
- Produces: `BookingAgenda({ bookings: Immutable.List, viewMode, currentDate })` (React component). Consumed by Task 9 (`BookingPanel/index.jsx`).

- [ ] **Step 1: Write the failing tests**

Create `app/frontend/features/Chat/BookingPanel/__tests__/BookingAgenda.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react";
import { List } from "immutable";
import { BookingAgenda } from "../BookingAgenda";

function booking(overrides = {}) {
  return {
    event_id: "Q1",
    starts_at: "2026-07-18T14:00:00+08:00",
    ends_at: "2026-07-18T15:00:00+08:00",
    status: "tentative",
    customer_full_name: "Jane Doe",
    pro_full_name: "Alice Cruz",
    pro_code: "PABC1",
    service: "Haircut",
    ...overrides,
  };
}

const currentDate = new Date("2026-07-18T00:00:00");

describe("BookingAgenda", () => {
  it("shows a day header and the booking under it", () => {
    render(<BookingAgenda bookings={new List([booking()])} viewMode="week" currentDate={currentDate} />);
    expect(screen.getByText("Sat, Jul 18")).toBeInTheDocument();
    expect(screen.getByText("Jane Doe")).toBeInTheDocument();
  });

  it("excludes a plain upcoming booking with no checkin_at", () => {
    const bookings = new List([
      booking({ event_id: "Q2", status: "upcoming", customer_full_name: "Walk In" }),
    ]);
    render(<BookingAgenda bookings={bookings} viewMode="week" currentDate={currentDate} />);
    expect(screen.queryByText("Walk In")).not.toBeInTheDocument();
  });

  it("includes an upcoming booking that has been checked in", () => {
    const bookings = new List([
      booking({
        event_id: "Q3",
        status: "upcoming",
        checkin_at: "2026-07-18T09:05:00+08:00",
        customer_full_name: "Checked In",
      }),
    ]);
    render(<BookingAgenda bookings={bookings} viewMode="week" currentDate={currentDate} />);
    expect(screen.getByText("Checked In")).toBeInTheDocument();
  });

  it("excludes a booking outside the visible range", () => {
    const bookings = new List([
      booking({ event_id: "Q4", starts_at: "2026-08-01T10:00:00+08:00", customer_full_name: "Later" }),
    ]);
    render(<BookingAgenda bookings={bookings} viewMode="week" currentDate={currentDate} />);
    expect(screen.queryByText("Later")).not.toBeInTheDocument();
  });

  it("shows an empty state when nothing is in range", () => {
    render(<BookingAgenda bookings={new List([])} viewMode="week" currentDate={currentDate} />);
    expect(screen.getByText(/no bookings scheduled/i)).toBeInTheDocument();
  });

  it("groups bookings on different days under separate headers", () => {
    const bookings = new List([
      booking({ event_id: "Q5", starts_at: "2026-07-18T10:00:00+08:00", customer_full_name: "Day One" }),
      booking({ event_id: "Q6", starts_at: "2026-07-20T10:00:00+08:00", customer_full_name: "Day Three" }),
    ]);
    render(<BookingAgenda bookings={bookings} viewMode="week" currentDate={currentDate} />);
    expect(screen.getByText("Sat, Jul 18")).toBeInTheDocument();
    expect(screen.getByText("Mon, Jul 20")).toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/BookingPanel/__tests__/BookingAgenda.test.jsx`
Expected: FAIL — module `../BookingAgenda` not found

- [ ] **Step 3: Implement `BookingAgenda.jsx`**

Create `app/frontend/features/Chat/BookingPanel/BookingAgenda.jsx`:

```jsx
import dayjs from "dayjs";
import { getRange, isBookingVisible } from "./dateRange";
import { AgendaRow } from "./AgendaRow";

export function BookingAgenda({ bookings, viewMode, currentDate }) {
  const [start, end] = getRange(viewMode, currentDate);

  const visible = bookings
    .filter(isBookingVisible)
    .filter((b) => {
      const startsAt = dayjs(b.starts_at);
      return !startsAt.isBefore(start) && !startsAt.isAfter(end);
    })
    .sortBy((b) => new Date(b.starts_at).getTime());

  if (visible.size === 0) {
    return (
      <div
        className="flex h-full items-center justify-center py-12 text-center text-sm"
        style={{ color: "var(--cc-panel-empty-text)" }}
      >
        No bookings scheduled
      </div>
    );
  }

  const byDay = visible.groupBy((b) => dayjs(b.starts_at).format("YYYY-MM-DD"));

  return (
    <div>
      {byDay.entrySeq().map(([dateKey, dayBookings]) => (
        <div key={dateKey}>
          <div
            className="px-4 py-1.5 text-xs font-semibold"
            style={{ color: "var(--cc-panel-header-text)" }}
          >
            {dayjs(dateKey).format("ddd, MMM D")}
          </div>
          {dayBookings.toArray().map((b) => (
            <AgendaRow key={b.event_id} booking={b} />
          ))}
        </div>
      ))}
    </div>
  );
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/BookingPanel/__tests__/BookingAgenda.test.jsx`
Expected: PASS (all tests)

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/BookingPanel/BookingAgenda.jsx app/frontend/features/Chat/BookingPanel/__tests__/BookingAgenda.test.jsx
git commit -m "✨ Add BookingPanel BookingAgenda component"
```

---

### Task 9: `BookingPanel/index.jsx` — panel shell, view toggle, and date nav

**Files:**
- Create: `app/frontend/features/Chat/BookingPanel/index.jsx`
- Create: `app/frontend/features/Chat/BookingPanel/__tests__/index.test.jsx`

**Interfaces:**
- Consumes: `useCareApp().bookings` (Task 5); `getRange`, `formatRangeLabel`, `shiftDate` from `./dateRange` (Task 6); `BookingAgenda` (Task 8); `PanelShell` from `../PanelShell` (existing).
- Produces: `BookingPanel()` (React component). Consumed by Task 10 (`App.tsx`).

- [ ] **Step 1: Write the failing tests**

Create `app/frontend/features/Chat/BookingPanel/__tests__/index.test.jsx`:

```jsx
import { useEffect } from "react";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { List } from "immutable";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { BookingPanel } from "../index";

function Seeder({ bookings, children }) {
  const { setBookings } = useCareApp();
  useEffect(() => {
    if (bookings) setBookings(bookings);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

function renderPanel({ bookings } = {}) {
  return render(
    <CareAppProvider>
      <Seeder bookings={bookings}>
        <BookingPanel />
      </Seeder>
    </CareAppProvider>,
  );
}

describe("BookingPanel", () => {
  it("shows the panel title", () => {
    renderPanel();
    expect(screen.getByText("Bookings")).toBeInTheDocument();
  });

  it("defaults to week view", () => {
    renderPanel();
    expect(screen.getByRole("tab", { name: "week" })).toHaveAttribute("aria-selected", "true");
  });

  it("switches to day view when the Day tab is clicked", async () => {
    const user = userEvent.setup();
    renderPanel();
    await user.click(screen.getByRole("tab", { name: "day" }));
    expect(screen.getByRole("tab", { name: "day" })).toHaveAttribute("aria-selected", "true");
    expect(screen.getByRole("tab", { name: "week" })).toHaveAttribute("aria-selected", "false");
  });

  it("shows a booking within the default week range", () => {
    const bookings = new List([
      {
        event_id: "Q1",
        starts_at: new Date().toISOString(),
        ends_at: new Date(Date.now() + 3600000).toISOString(),
        status: "tentative",
        customer_full_name: "Jane Doe",
        pro_code: "PABC1",
        pro_full_name: "Alice Cruz",
        service: "Haircut",
      },
    ]);
    renderPanel({ bookings });
    expect(screen.getByText("Jane Doe")).toBeInTheDocument();
  });

  it("moves the range forward when Next is clicked", async () => {
    const user = userEvent.setup();
    renderPanel();
    const before = screen.getByLabelText("Current range").textContent;
    await user.click(screen.getByRole("button", { name: /next/i }));
    const after = screen.getByLabelText("Current range").textContent;
    expect(after).not.toBe(before);
  });
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/BookingPanel/__tests__/index.test.jsx`
Expected: FAIL — module `../index` not found

- [ ] **Step 3: Implement `index.jsx`**

Create `app/frontend/features/Chat/BookingPanel/index.jsx`:

```jsx
import { useState } from "react";
import { ChevronLeftIcon, ChevronRightIcon } from "@heroicons/react/24/outline";
import { PanelShell } from "../PanelShell";
import { useCareApp } from "../CareAppContext";
import { BookingAgenda } from "./BookingAgenda";
import { formatRangeLabel, shiftDate } from "./dateRange";

const VIEW_MODES = ["day", "week", "month"];

export function BookingPanel() {
  const { bookings } = useCareApp();
  const [viewMode, setViewMode] = useState("week");
  const [currentDate, setCurrentDate] = useState(() => new Date());

  return (
    <PanelShell title="Bookings">
      <div
        className="flex items-center justify-between border-b px-4 py-2"
        style={{ borderColor: "var(--cc-panel-divider)" }}
      >
        <button
          type="button"
          aria-label="Previous"
          onClick={() => setCurrentDate((d) => shiftDate(d, viewMode, -1))}
        >
          <ChevronLeftIcon className="size-4" />
        </button>
        <span aria-label="Current range" className="text-sm font-medium">
          {formatRangeLabel(viewMode, currentDate)}
        </span>
        <button
          type="button"
          aria-label="Next"
          onClick={() => setCurrentDate((d) => shiftDate(d, viewMode, 1))}
        >
          <ChevronRightIcon className="size-4" />
        </button>
      </div>

      <div className="flex gap-1 border-b px-4 py-2" style={{ borderColor: "var(--cc-panel-divider)" }} role="tablist">
        {VIEW_MODES.map((mode) => (
          <button
            key={mode}
            type="button"
            role="tab"
            aria-selected={viewMode === mode}
            onClick={() => setViewMode(mode)}
            className="rounded px-2 py-1 text-xs capitalize"
            style={{
              background: viewMode === mode ? "var(--cc-accent)" : "transparent",
              color: viewMode === mode ? "var(--cc-accent-text)" : "var(--cc-panel-header-text)",
            }}
          >
            {mode}
          </button>
        ))}
      </div>

      <BookingAgenda bookings={bookings} viewMode={viewMode} currentDate={currentDate} />
    </PanelShell>
  );
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/BookingPanel/__tests__/index.test.jsx`
Expected: PASS (all tests)

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/BookingPanel/index.jsx app/frontend/features/Chat/BookingPanel/__tests__/index.test.jsx
git commit -m "✨ Add BookingPanel shell with view toggle and date navigation"
```

---

### Task 10: Replace `AnalyticsPanel` with `BookingPanel` in routing and the rail

**Files:**
- Modify: `app/frontend/App.tsx`
- Modify: `app/frontend/features/Chat/RightRail/index.jsx`
- Modify: `app/frontend/features/Chat/RightRail/__tests__/index.test.jsx`
- Delete: `app/frontend/features/Chat/AnalyticsPanel/index.jsx`
- Delete: `app/frontend/features/Chat/AnalyticsPanel/__tests__/index.test.jsx`

**Interfaces:**
- Consumes: `BookingPanel` (Task 9); `isBookingVisible` from `../BookingPanel/dateRange` (Task 6).

- [ ] **Step 1: Write the failing tests**

In `app/frontend/features/Chat/RightRail/__tests__/index.test.jsx`, replace the whole file's Analytics-related assertions. Change:

```jsx
  it("renders four rail icons (Queue, Register, Providers, Analytics)", () => {
    renderRail();
    expect(screen.getByRole("link", { name: /queue/i })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: /register/i })).toBeInTheDocument();
    expect(
      screen.getByRole("link", { name: /providers/i }),
    ).toBeInTheDocument();
    expect(
      screen.getByRole("link", { name: /analytics/i }),
    ).toBeInTheDocument();
  });
```

to:

```jsx
  it("renders four rail icons (Queue, Register, Providers, Bookings)", () => {
    renderRail();
    expect(screen.getByRole("link", { name: /queue/i })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: /register/i })).toBeInTheDocument();
    expect(
      screen.getByRole("link", { name: /providers/i }),
    ).toBeInTheDocument();
    expect(
      screen.getByRole("link", { name: /bookings/i }),
    ).toBeInTheDocument();
  });
```

Change:

```jsx
  it("never shows an analytics badge", () => {
    renderRail({ seed: { customers: WAITING_CUSTOMERS } });
    const analyticsLink = screen.getByRole("link", { name: /analytics/i });
    expect(analyticsLink).not.toHaveTextContent(/\d/);
  });
```

to:

```jsx
  it("shows a bookings badge counting visible bookings in the next 7 days", () => {
    const bookings = new List([
      { event_id: "Q1", status: "tentative", starts_at: new Date().toISOString() },
      { event_id: "Q2", status: "upcoming", starts_at: new Date().toISOString() }, // no checkin_at, excluded
    ]);
    renderRail({ seed: { bookings } });
    const bookingsLink = screen.getByRole("link", { name: /bookings/i });
    expect(bookingsLink).toHaveTextContent("1");
  });
```

Also update the `ContextSeeder` helper at the top of the file, changing:

```jsx
function ContextSeeder({ seed, children }) {
  const { setCustomers, setOrders, setProviders } = useCareApp();
  useEffect(() => {
    if (seed?.customers) setCustomers(seed.customers);
    if (seed?.orders) setOrders(seed.orders);
    if (seed?.providers) setProviders(seed.providers);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}
```

to:

```jsx
function ContextSeeder({ seed, children }) {
  const { setCustomers, setOrders, setProviders, setBookings } = useCareApp();
  useEffect(() => {
    if (seed?.customers) setCustomers(seed.customers);
    if (seed?.orders) setOrders(seed.orders);
    if (seed?.providers) setProviders(seed.providers);
    if (seed?.bookings) setBookings(seed.bookings);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/RightRail/__tests__/index.test.jsx`
Expected: FAIL — no link named `/bookings/i` found; old `/analytics/i` assertions gone but component still renders "Analytics"

- [ ] **Step 3: Update `RightRail/index.jsx`**

In `app/frontend/features/Chat/RightRail/index.jsx`, change the import block:

```jsx
import {
  IdentificationIcon,
  ChartBarIcon,
  XMarkIcon,
} from "@heroicons/react/24/solid";
import {
  useCareApp,
  filterCustomersByBookings,
  filterOrdersByStatus,
} from "../CareAppContext";
import { useSidebarCollapse } from "@/layouts/AppSidebarLayout";
import { RailIcon } from "./RailIcon";
import { CashRegisterIcon } from "./CashRegisterIcon";
import { QueueIcon } from "./QueueIcon";
```

to:

```jsx
import {
  IdentificationIcon,
  CalendarDaysIcon,
  XMarkIcon,
} from "@heroicons/react/24/solid";
import {
  useCareApp,
  filterCustomersByBookings,
  filterOrdersByStatus,
} from "../CareAppContext";
import { isBookingVisible } from "../BookingPanel/dateRange";
import { useSidebarCollapse } from "@/layouts/AppSidebarLayout";
import { RailIcon } from "./RailIcon";
import { CashRegisterIcon } from "./CashRegisterIcon";
import { QueueIcon } from "./QueueIcon";
import dayjs from "dayjs";
```

Change the component body's data hooks:

```jsx
export function RightRail() {
  const location = useLocation();
  const navigate = useNavigate();
  const { customers, orders, providers } = useCareApp();
  const { collapse } = useSidebarCollapse();

  const isOpen = location.pathname !== "/";

  useEffect(() => {
    if (isOpen) collapse();
  }, [isOpen]);

  const queueCount = useMemo(
    () =>
      filterCustomersByBookings(customers, ["Upcoming", "In session"], (b) => b)
        .size,
    [customers],
  );
  const registerCount = useMemo(
    () => filterOrdersByStatus(orders, "checking_out").size,
    [orders],
  );
```

to:

```jsx
export function RightRail() {
  const location = useLocation();
  const navigate = useNavigate();
  const { customers, orders, providers, bookings } = useCareApp();
  const { collapse } = useSidebarCollapse();

  const isOpen = location.pathname !== "/";

  useEffect(() => {
    if (isOpen) collapse();
  }, [isOpen]);

  const queueCount = useMemo(
    () =>
      filterCustomersByBookings(customers, ["Upcoming", "In session"], (b) => b)
        .size,
    [customers],
  );
  const registerCount = useMemo(
    () => filterOrdersByStatus(orders, "checking_out").size,
    [orders],
  );
  const bookingsCount = useMemo(() => {
    const horizon = dayjs().add(7, "day");
    return bookings.filter(
      (b) => isBookingVisible(b) && !dayjs(b.starts_at).isAfter(horizon),
    ).size;
  }, [bookings]);
```

Finally, change the Analytics `RailIcon`:

```jsx
      <RailIcon
        to="/analytics"
        label="Analytics"
        badge={0}
        icon={<ChartBarIcon className="size-6" />}
      />
```

to:

```jsx
      <RailIcon
        to="/bookings"
        label="Bookings"
        badge={bookingsCount}
        icon={<CalendarDaysIcon className="size-6" />}
      />
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/RightRail/__tests__/index.test.jsx`
Expected: PASS (all tests)

- [ ] **Step 5: Update `App.tsx` routing**

In `app/frontend/App.tsx`, change:

```tsx
import { OrdersPanel } from "@/features/Chat/OrdersPanel";
import { ProvidersPanel } from "@/features/Chat/ProvidersPanel";
import { AnalyticsPanel } from "@/features/Chat/AnalyticsPanel";
import { CareAppProvider } from "@/features/Chat/CareAppContext";
```

to:

```tsx
import { OrdersPanel } from "@/features/Chat/OrdersPanel";
import { ProvidersPanel } from "@/features/Chat/ProvidersPanel";
import { BookingPanel } from "@/features/Chat/BookingPanel";
import { CareAppProvider } from "@/features/Chat/CareAppContext";
```

and change:

```tsx
          <Route path="providers" element={<ProvidersPanel />} />
          <Route path="analytics" element={<AnalyticsPanel />} />
          <Route path="checkout/:orderIds" element={<OrderCheckoutPanel />} />
```

to:

```tsx
          <Route path="providers" element={<ProvidersPanel />} />
          <Route path="bookings" element={<BookingPanel />} />
          <Route path="checkout/:orderIds" element={<OrderCheckoutPanel />} />
```

- [ ] **Step 6: Remove `AnalyticsPanel`**

Delete the whole directory (both `index.jsx` and `__tests__/index.test.jsx`):

```bash
git rm -r app/frontend/features/Chat/AnalyticsPanel
```

- [ ] **Step 7: Run the full frontend suite**

Run: `npm test`
Expected: PASS — no remaining references to `AnalyticsPanel` or `ChartBarIcon` in `App.tsx`/`RightRail`, all `BookingPanel` and `RightRail` tests green.

- [ ] **Step 8: Commit**

```bash
git add app/frontend/App.tsx app/frontend/features/Chat/RightRail/index.jsx app/frontend/features/Chat/RightRail/__tests__/index.test.jsx
git commit -m "♻️ Replace Analytics panel with Booking panel in routing and rail"
```

---

### Task 11: Full-suite verification and manual smoke check

**Files:** none (verification only)

- [ ] **Step 1: Run the full backend suite**

Run: `with-rvm bin/rspec`
Expected: PASS, with no new failures beyond any pre-existing unrelated flakes (check `docs/superpowers/*` notes or ask the user if an unrelated failure is unfamiliar — do not silently ignore a new one).

- [ ] **Step 2: Run the full frontend suite**

Run: `npm test`
Expected: PASS

- [ ] **Step 3: Rubocop across all changed Ruby files**

Run: `with-rvm bundle exec rubocop app/domains/calendar/models/event.rb app/domains/re_act/models/broadcaster.rb app/domains/re_act/agents/tools/broadcasts.rb app/domains/re_act/agents/tools/book_appointment.rb app/domains/re_act/agents/tools/cancel_booking.rb app/domains/re_act/agents/tools/reschedule_booking.rb app/domains/re_act/agents/tools/check_in_booking.rb app/domains/assistant/jobs/broadcast_on_subscribe_job.rb spec/domains/calendar/models/event_spec.rb spec/domains/re_act/models/broadcaster_spec.rb spec/domains/re_act/agents/tools/broadcasts_spec.rb spec/domains/re_act/agents/tools/book_appointment_spec.rb spec/domains/re_act/agents/tools/cancel_booking_spec.rb spec/domains/re_act/agents/tools/reschedule_booking_spec.rb spec/domains/re_act/agents/tools/check_in_booking_spec.rb spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb`
Expected: no offenses

- [ ] **Step 4: Manual verification with `bin/dev`**

Run: `bin/dev` (or the project's usual dev-server command)

1. Open the app, sign in, navigate to the chat page.
2. Click the Bookings rail icon (calendar icon, where Analytics used to be). Confirm the panel opens showing "Bookings" as the title, defaults to Week view, and either shows any seeded tentative bookings grouped by day or the "No bookings scheduled" empty state.
3. Via the chat assistant, book an appointment for a customer with a provider (e.g., "book Jane Doe with Alice Cruz next Monday at 10am"). Confirm the new booking appears in the panel live, without a page refresh, once the range includes that date.
4. Switch between Day / Week / Month and use the prev/next arrows; confirm the range label and visible bookings update correctly.
5. Click a booking row; confirm it expands to show provider, service, and duration, and collapses again on a second click.
6. If a check-in tool is reachable from chat for a today-dated booking, check one in and confirm it stays visible in the panel (still `upcoming` + `checkin_at`).

- [ ] **Step 5: Report results to the user**

Summarize pass/fail for backend suite, frontend suite, rubocop, and the manual walkthrough. Do not claim the feature is complete unless all four are confirmed.

---

## Self-Review Notes

- **Spec coverage:** Task 1 covers the design's §1/§2 (scope + payload). Tasks 2–3 cover §3's broadcast plumbing, including all four tool call sites named in the design. Task 4 covers §3's `BroadcastOnSubscribeJob` seeding, including the 90-day horizon. Tasks 5–9 cover §4's full frontend shape (context slice, `AgendaRow`, `BookingAgenda`, panel shell, routing/rail swap). Task 11 covers the design's Testing and Manual verification sections.
- **Placeholder scan:** no TBD/TODO; every step shows exact code or exact shell commands.
- **Type/name consistency checked:** `bookings` (state) / `setBookings` (setter) used identically across Tasks 5, 9, 10; `isBookingVisible` imported with the same signature in Tasks 8 and 10; `getRange`/`formatRangeLabel`/`shiftDate` used identically in Tasks 8 and 9; `to_string_hash_booking` and `booking_panel` scope names match between Task 1's production code and every later task that consumes them (Tasks 2 and 4).
