# Booking Agent Delegate Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `Assistant::BookingAgent` — a recursive `ReactAgent` delegate (`ask_booking`) that schedules, lists, cancels, and reschedules a customer's future appointments (`Calendar::Event`, `status: :tentative`) — the first real consumer of the already-merged `ReactAgent::DELEGATES` plugin system.

**Architecture:** A new domain-layer `:book` validation context + `Event.book!` factory on `Calendar::Event` (plus a real bug fix in the shared slot-capacity check, found during design verification). Five new tools under `Assistant::BookingAgent::Tools::*`. A new `Assistant::BookingAgent < Assistant::ReactAgent` with its own `StepAgent`/`StepSchema`/`Prompt`, registered in the root's `DELEGATES`. Zero changes to `react_agent.rb`'s loop, `delegation.rb`, or `confirmation.rb` — the subclass-configuration surface already covers this.

**Tech Stack:** Rails, ros-apartment multi-tenant, RSpec (FactoryBot, real DB records over mocks — no VCR needed for any of this work except the root-prompt re-recording pass in Task 8), dry-monads (`Success`/`Failure`) already used by `WorkingHourSchedule`.

## Global Constraints

- Design doc: `docs/superpowers/specs/2026-07-04-booking-agent-delegate-design.md` — read it for full context/rationale before starting.
- Ruby commands run through RVM: prefix with `with-rvm` (`~/bin/with-rvm` if not on PATH). Prefer `rtk` command prefix (e.g. `rtk git add …`, `rtk proxy with-rvm bundle exec rspec …`).
- Freeze constant values. Prefer symbols for hash-structure defaults. Match existing style (aligned `=`, endless method defs like `def self.read? = false`).
- Booking tools live under `Assistant::BookingAgent::Tools::*` (own namespace), NOT the shared `Assistant::Tools::*`/`ToolRegistry` (that registry also feeds Orchestrator's category classifier — mixing in booking would be scope creep).
- `booking_code` is always the event's existing `hashid` (prefix `Q`) — no new code prefix.
- Commit messages use gitmoji (see repo convention), no Co-Authored-By trailer.
- Run rubocop on every changed file before each task's commit; fix offenses.

## File Structure

| File | Responsibility |
|---|---|
| `app/domains/calendar/models/event.rb` | `:book` validation context, `Event.book!` factory, date-aware uniqueness |
| `app/models/concerns/working_hour_schedule/blocked_schedule.rb` | per-specific-date capacity fix (`query_calendar_events`) |
| `spec/models/calendar/event_book_spec.rb` (new) | `Event.book!` coverage |
| `spec/models/concerns/working_hour_schedule_spec.rb` (extend) | the different-date-same-weekday edge case |
| `spec/factories/calendar/events_factory.rb` (extend) | `:tentative_booking` trait |
| `app/domains/assistant/services/booking_agent/tools/{book_appointment,list_available_slots,list_bookings,cancel_booking,reschedule_booking}.rb` (new) | the 5 booking tools |
| `spec/domains/assistant/booking_agent/tools/*_spec.rb` (new) | tool specs |
| `app/domains/assistant/services/booking_agent.rb` (new) | `BookingAgent < ReactAgent` — TOOLBOX/DELEGATES/DESCRIPTION/ELICITATION, class-method overrides |
| `app/domains/assistant/services/booking_agent/step_schema.rb` (new) | `BookingAgent::StepSchema` |
| `app/domains/assistant/services/booking_agent/step_agent.rb` (new) | `BookingAgent::StepAgent` |
| `app/domains/assistant/services/booking_agent/prompt.rb` (new) | `BookingAgent::Prompt.build` |
| `spec/domains/assistant/booking_agent_spec.rb` (new) | BookingAgent's own ReAct loop, deterministic |
| `app/domains/assistant/services/react_agent.rb` | register `ask_booking` in `DELEGATES` |
| `spec/domains/assistant/react_agent/delegates_spec.rb` (extend) | registry/prompt wiring assertions |
| `docs/assistant/react-agent-feature.md`, `app/domains/assistant/ARCHITECTURE.md` | docs (Task 8) |

Verified facts the implementer can rely on (checked against current code and, where noted, against the real DB via temporary patches that were reverted):

- `Provider::Profile` already `include WorkingHourSchedule` and has `alias_method :bookings, :events`.
- `create(:provider_profile)` sets up default working hours automatically (`after(:create)` hook calls `working_hours.setup_default_working_hours` unless the `:without_default_working_hours` trait is used) — in test env, `WorkingHours::Config.working_hours` covers `00:00`–`23:59` every day, so a plain `create(:provider_profile)` already has full-day availability. `Calendar::WorkingHour#opening`/`#closing` are **plain integer hour-of-day columns** (e.g. `9`, `17`) — do NOT call `.hour` on them when building a range to iterate (that converts them to `ActiveSupport::Duration`, e.g. `9.hours` = 32400 seconds — wrong for iteration). `slots` defaults to `30` in the schema; the factory (`spec/factories/calendar/working_hour_factory.rb`) sets `slots { 1 }`.
- `Calendar::Event#queue_status` / the `already_booked`/`slot_limit`/`blocked` locale keys under `activerecord.attributes.calendar/event.*` exist for `starts_at`/`working_hour`/`customer` but NOT for the `tentative`/`cancelled` status names under `calendar/event/queue.*` — `human_attribute_name` falls back to Rails' default humanization for those (e.g. "Tentative"). This is a pre-existing gap, not something this plan fixes.
- `Assistant::ReactAgent::StepSchema`'s `enum: ReactAgent.actions` is evaluated eagerly at class-load time — `BookingAgent` needs its OWN `StepSchema` (cannot reuse the root's, which is hardcoded to the root's action list). This eager-evaluation-at-load-time pattern is Zeitwerk-safe: referencing `BookingAgent` inside `booking_agent/step_schema.rb`'s class body triggers autoloading of `booking_agent.rb` first (Ruby's `class Foo` reopen-or-define syntax autoloads `Foo` before continuing), so `BookingAgent.actions`'s dependencies (`toolbox`/`delegates` class-method overrides) are guaranteed defined by the time `enum: BookingAgent.actions` runs — exactly the same mechanism already relied on by the root's own `react_agent/step_schema.rb`.
- `Assistant::BookingAgent::StepAgent` must reference `ReactAgent::MODEL`/`ReactAgent::PROVIDER` **fully qualified** (not bare `MODEL`/`PROVIDER`) — those constants live on `ReactAgent`, not on `BookingAgent`, and Ruby's lexical constant lookup for a nested class only checks each enclosing module's own constant table (not inherited ones), so a bare reference would raise `NameError`.
- `DisambiguationGuard`'s `GUARDED_CUSTOMER_WRITES = %w[create_customer queue_customer start_queued_session]` doesn't include any booking action — the guard is a safe no-op for `BookingAgent`'s own steps, no extra wiring needed.
- **Empirically verified and reverted** (temporary patch + scratch spec run against the real DB, then `git checkout --`): the `:book` context wiring, `Event.book!`, the date-aware uniqueness fix, and the `BlockedSchedule` per-date fix all work together correctly, and the full existing `spec/models/concerns/working_hour_schedule_spec.rb` (26 examples) + `queue_customer_spec.rb` + `Event.enqueue!`/`enqueue_and_start!` specs (42 examples total) pass unchanged against the `BlockedSchedule` fix.

---

### Task 1: Domain layer — `:book` context, `Event.book!`, date-aware uniqueness, per-date capacity fix

**Files:**
- Modify: `app/domains/calendar/models/event.rb`
- Modify: `app/models/concerns/working_hour_schedule/blocked_schedule.rb`
- Modify: `spec/factories/calendar/events_factory.rb`
- Test: `spec/models/calendar/event_book_spec.rb` (new)
- Test: `spec/models/concerns/working_hour_schedule_spec.rb` (extend)

**Interfaces:**
- Produces: `Calendar::Event.book!(customer:, provider:, starts_at:, ends_at: nil, title: nil)` → persisted `Calendar::Event` (`status: :tentative`) or raises `ActiveRecord::RecordInvalid`. New validation context `:book` accepted by `verify_booked_slot_availability`/`verify_customer_uniqueness`. `spec/factories/calendar/events_factory.rb`'s new `:tentative_booking` trait.
- Consumes: existing `verify_schedule_availability`/`verify_booked_slot_availability`/`verify_customer_uniqueness`, `WorkingHourSchedule#booked_slot_availability`.

- [ ] **Step 1: Write the failing tests**

Create `spec/models/calendar/event_book_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::Event, ".book!" do
  let(:customer) { create(:customer_record) }
  let(:provider) { create(:provider_profile, :without_default_working_hours) }
  let(:monday)   { Date.current.next_occurring(:monday) }

  before do
    create(:calendar_working_hour, owner: provider, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
  end

  it "creates an event in :tentative state at the given future date/time" do
    starts_at = monday.in_time_zone.change(hour: 10)
    event = described_class.book!(customer: customer, provider: provider, starts_at: starts_at)

    expect(event).to be_persisted
    expect(event).to be_status_tentative
    expect(event.starts_at).to eq(starts_at)
    expect(event.ends_at).to eq(starts_at + 1.hour)
  end

  it "links customer + polymorphic owner correctly" do
    event = described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))
    expect(event.customer).to eq(customer)
    expect(event.owner).to eq(provider)
  end

  it "accepts an explicit ends_at instead of the default 1-hour duration" do
    starts_at = monday.in_time_zone.change(hour: 10)
    ends_at   = starts_at + 30.minutes
    event = described_class.book!(customer: customer, provider: provider, starts_at: starts_at, ends_at: ends_at)

    expect(event.ends_at).to eq(ends_at)
  end

  it "is not capped to today (the :queue context's same-day restriction does not apply)" do
    far_future = 4.weeks.from_now.change(hour: 10)
    create(:calendar_working_hour, owner: provider, wday: far_future.wday, opening: 9, closing: 17, slots: 1)

    expect(described_class.book!(customer: customer, provider: provider, starts_at: far_future)).to be_persisted
  end

  it "enforces the working hour's slot capacity on the SAME date" do
    other_customer = create(:customer_record)
    described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))

    expect {
      described_class.book!(customer: other_customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))
    }.to raise_error(ActiveRecord::RecordInvalid, /slot/i)
  end

  it "does NOT pool capacity across different dates sharing the same weekday" do
    other_customer = create(:customer_record)
    described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))
    following_monday_10 = (monday + 7.days).in_time_zone.change(hour: 10)

    expect {
      described_class.book!(customer: other_customer, provider: provider, starts_at: following_monday_10)
    }.not_to raise_error
  end

  it "rejects a second same-day booking for the same customer+provider (date-aware uniqueness)" do
    described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 9))

    expect {
      described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 11))
    }.to raise_error(ActiveRecord::RecordInvalid, /currently|booked/i)
  end

  it "allows the same customer+provider to hold bookings on DIFFERENT future days" do
    described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))
    following_monday_11 = (monday + 7.days).in_time_zone.change(hour: 11)
    create(:calendar_working_hour, owner: provider, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 2)

    expect {
      described_class.book!(customer: customer, provider: provider, starts_at: following_monday_11)
    }.not_to raise_error
  end

  it "is transactional — failure to save rolls back the event" do
    allow_any_instance_of(described_class).to receive(:save!).and_raise(ActiveRecord::RecordInvalid.new(described_class.new))

    expect {
      begin
        described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))
      rescue ActiveRecord::RecordInvalid
      end
    }.not_to change(described_class, :count)
  end
end
```

Append to `spec/models/concerns/working_hour_schedule_spec.rb`, inside the existing `describe "#events" do describe ".blocked?" do` block (after the `"when scheduled date is available by calendar event"` context, so it sits next to the case it discriminates from):

```ruby
      context "when a booked event shares the same weekday but a DIFFERENT calendar date" do
        # Discriminates a real bug found during booking-agent design verification:
        # query_calendar_events used to filter via `.on(datetime)`, which only
        # bounds "before/after this instant" — not "on this specific day" — so
        # capacity pooled across every future date sharing a weekday+hour.
        # Every other case in this file uses dates 1-3 days apart, which
        # usually land on different weekdays and never exercised this path.
        let!(:booked_calendar_event) do
          create(:calendar_event, owner: owner, booked_date: WorkingHours.next_working_time(1.day.from_now))
        end
        let(:same_weekday_next_week) { WorkingHours.next_working_time(1.day.from_now) + 1.week }

        it "is NOT blocked for the same weekday+time one week later" do
          expect(owner.events.blocked?(same_weekday_next_week)).to be false
        end
      end
```

- [ ] **Step 2: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/models/calendar/event_book_spec.rb spec/models/concerns/working_hour_schedule_spec.rb
```

Expected: `event_book_spec.rb` — every example FAILS with `NoMethodError: undefined method 'book!'`. The new `working_hour_schedule_spec.rb` example FAILS (`same_weekday_next_week` is currently blocked, expected `false`, got `true`).

- [ ] **Step 3: Fix `BlockedSchedule#query_calendar_events`**

In `app/models/concerns/working_hour_schedule/blocked_schedule.rb`, replace:

```ruby
    def query_calendar_events(datetime)
      calendar_events.on(datetime).max_date(max_future_date)
    end
```

with:

```ruby
    # Events overlapping datetime's specific calendar day — NOT `.on(datetime)`,
    # which only bounds "before/after this instant" and pools capacity across
    # every future date sharing the same weekday+time. Multi-day events (a
    # 3-day block starting yesterday) still match via the range overlap.
    def query_calendar_events(datetime)
      calendar_events.where(ends_at: datetime.beginning_of_day..)
        .where(starts_at: ..datetime.end_of_day)
        .max_date(max_future_date)
    end
```

- [ ] **Step 4: Run the working_hour_schedule_spec to verify the fix and zero regressions**

```bash
rtk proxy with-rvm bundle exec rspec spec/models/concerns/working_hour_schedule_spec.rb
```

Expected: all 27 examples PASS (26 pre-existing + the new one), including the pre-existing "3 days" multi-day-blocking case and "available by calendar event" case.

- [ ] **Step 5: Add the `:book` validation context**

In `app/domains/calendar/models/event.rb`, replace:

```ruby
    with_options unless: -> { validation_context == :create_overlapping_event } do
      validate :verify_booked_slot_availability, on: [:queue]
    end

    validate :verify_customer_uniqueness, on: [:queue]
```

with:

```ruby
    with_options unless: -> { validation_context == :create_overlapping_event } do
      validate :verify_booked_slot_availability, on: [:queue, :book]
    end

    validate :verify_customer_uniqueness, on: [:queue, :book]
```

- [ ] **Step 6: Add `Event.book!`**

In `app/domains/calendar/models/event.rb`, right after `self.enqueue_and_start!` (before `scope :on,`), add:

```ruby
    def self.book!(customer:, provider:, starts_at:, ends_at: nil, title: nil)
      transaction do
        resolved_title = title.presence || Customer.t(:appointment, name: customer.full_name)
        event = new(customer: customer, owner: provider, starts_at: starts_at, ends_at: ends_at)
        event.with_details(title: resolved_title)
        event.status = :tentative
        event.save!(context: :book)
        event
      end
    end
```

- [ ] **Step 7: Make `verify_customer_uniqueness` date-aware**

In `app/domains/calendar/models/event.rb`, replace:

```ruby
    def verify_customer_uniqueness
      events_not_done_today = self.class.not_done.on(Time.zone.now.beginning_of_day)
      events_not_done_today = events_not_done_today.where.not(id: id) if persisted? && id?
      if events_not_done_today.exists?(customer: customer)
        errors.add(
          :customer,
          :already_booked,
          name: customer.name,
          status: queue_status
        )
      end
    end
```

with:

```ruby
    def verify_customer_uniqueness
      events_not_done = if validation_context == :book
                          self.class.not_done.where(starts_at: starts_at.all_day)
                        else
                          self.class.not_done.on(Time.zone.now.beginning_of_day)
                        end
      events_not_done = events_not_done.where.not(id: id) if persisted? && id?
      if events_not_done.exists?(customer: customer)
        errors.add(
          :customer,
          :already_booked,
          name: customer.name,
          status: queue_status
        )
      end
    end
```

- [ ] **Step 8: Add the `:tentative_booking` factory trait**

In `spec/factories/calendar/events_factory.rb`, after the `:in_session_customer` trait, add:

```ruby
    trait :tentative_booking do
      customer factory: %i[customer_record]

      to_create do |e|
        e.with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.status = :tentative
        e.save!(context: :book)
      end
    end
```

- [ ] **Step 9: Run all Task 1 tests**

```bash
rtk proxy with-rvm bundle exec rspec spec/models/calendar/event_book_spec.rb spec/models/concerns/working_hour_schedule_spec.rb spec/domains/assistant/tools/queue_customer_spec.rb spec/models/calendar/event_enqueue_spec.rb spec/models/calendar/event_enqueue_and_start_spec.rb
```

Expected: all PASS (the last three prove zero regression on the pre-existing walk-in queue path).

- [ ] **Step 10: Rubocop + commit**

```bash
rtk proxy with-rvm bundle exec rubocop app/domains/calendar/models/event.rb app/models/concerns/working_hour_schedule/blocked_schedule.rb spec/models/calendar/event_book_spec.rb spec/models/concerns/working_hour_schedule_spec.rb spec/factories/calendar/events_factory.rb
rtk git add app/domains/calendar/models/event.rb app/models/concerns/working_hour_schedule/blocked_schedule.rb spec/models/calendar/event_book_spec.rb spec/models/concerns/working_hour_schedule_spec.rb spec/factories/calendar/events_factory.rb
rtk git commit -m "✨ Add Event.book! and a :book validation context; fix per-date slot capacity"
```

---

### Task 2: Tool — `BookAppointment`

**Files:**
- Create: `app/domains/assistant/services/booking_agent/tools/book_appointment.rb`
- Test: `spec/domains/assistant/booking_agent/tools/book_appointment_spec.rb` (new)

**Interfaces:**
- Consumes: `Calendar::Event.book!` (Task 1), `Assistant::Tools::Base#find_customer_code`/`#broadcast_customers`/`#broadcast_providers`.
- Produces: `Assistant::BookingAgent::Tools::BookAppointment` (`read? = false`, `write? = true`, `trusted? = true`), `#execute(customer_code:, provider_code:, starts_at:, duration_minutes: nil)` → `{booking_code:, customer_code:, provider_code:, starts_at:, ends_at:, summary:}` or `{error: ...}`.

- [ ] **Step 1: Write the failing tests**

Create `spec/domains/assistant/booking_agent/tools/book_appointment_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent::Tools::BookAppointment do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class < RubyLLM::Tool).to be true }
    it { expect(described_class.trusted?).to be true }
  end

  describe "#execute" do
    let!(:carl)     { create(:customer_record, name: "Carl Booking") }
    let!(:alice)    { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday)    { Date.current.next_occurring(:monday) }
    let(:starts_at) { monday.in_time_zone.change(hour: 10) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
    end

    it "creates a tentative Calendar::Event for the customer+provider" do
      expect do
        described_class.new.execute(customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)
      end.to change(Calendar::Event, :count).by(1)

      created = Calendar::Event.order(:created_at).last
      expect(created.customer).to eq(carl)
      expect(created.owner).to eq(alice)
      expect(created).to be_status_tentative
    end

    it "returns booking_code, customer_code, provider_code, starts_at, ends_at, summary" do
      result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)

      expect(result[:booking_code]).to be_present
      expect(result[:customer_code]).to eq(carl.code)
      expect(result[:provider_code]).to eq(alice.code)
      expect(result[:starts_at]).to eq(starts_at.iso8601)
      expect(result[:ends_at]).to eq((starts_at + 1.hour).iso8601)
      expect(result[:summary]).to match(/Carl Booking/).and match(/Alice Cruz/)
    end

    it "accepts duration_minutes and computes ends_at accordingly" do
      result = described_class.new.execute(
        customer_code: carl.code, provider_code: alice.code,
        starts_at: starts_at.iso8601, duration_minutes: 30
      )

      expect(result[:ends_at]).to eq((starts_at + 30.minutes).iso8601)
    end

    it "returns not_found for unknown customer_code" do
      result = described_class.new.execute(customer_code: "CZZZZZ", provider_code: alice.code, starts_at: starts_at.iso8601)
      expect(result).to include(error: "not_found")
    end

    it "returns provider_not_found for unknown provider_code" do
      result = described_class.new.execute(customer_code: carl.code, provider_code: "PZZZZZ", starts_at: starts_at.iso8601)
      expect(result).to include(error: "provider_not_found")
    end

    it "returns invalid_datetime for an unparseable starts_at" do
      result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code, starts_at: "not a date")
      expect(result).to include(error: "invalid_datetime")
    end

    it "returns a structured invalid error when the slot is at capacity" do
      described_class.new.execute(customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)
      other = create(:customer_record, name: "Dee Other")

      result = described_class.new.execute(customer_code: other.code, provider_code: alice.code, starts_at: starts_at.iso8601)

      expect(result[:error]).to eq("invalid")
      expect(result[:message]).to be_present
    end
  end
end
```

- [ ] **Step 2: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent/tools/book_appointment_spec.rb
```

Expected: FAIL — `uninitialized constant Assistant::BookingAgent`.

- [ ] **Step 3: Create the tool**

```ruby
# frozen_string_literal: true

module Assistant
  class BookingAgent
    module Tools
      class BookAppointment < Assistant::Tools::Base
        description "Schedule a future appointment for a customer with a provider " \
                    "(not today's walk-in queue). Reports back a conflict reason if the " \
                    "time is unavailable so a different time can be proposed."
        param :customer_code, type: :string, required: true, desc: "Customer code (e.g. CABC1)"
        param :provider_code, type: :string, required: true, desc: "Provider code (e.g. PABC1)"
        param :starts_at,
          type: :string,
          required: true,
          desc: "ISO8601 date-time for the appointment start (e.g. 2026-07-14T14:00:00+08:00)"
        param :duration_minutes,
          type: :integer,
          required: false,
          desc: "Appointment length in minutes. Omit for the default (60)."

        def self.read?    = false
        def self.write?   = true
        def self.trusted? = true

        def execute(customer_code:, provider_code:, starts_at:, duration_minutes: nil)
          customer = find_customer_code(customer_code)
          return {error: "not_found"} unless customer

          provider = Provider::Profile.find_by(code: provider_code)
          return {error: "provider_not_found"} unless provider

          parsed_starts_at = parse_datetime(starts_at)
          return {error: "invalid_datetime"} unless parsed_starts_at

          event = Calendar::Event.book!(
            customer: customer,
            provider: provider,
            starts_at: parsed_starts_at,
            ends_at: duration_minutes ? parsed_starts_at + duration_minutes.minutes : nil
          )

          broadcast_customers customer
          broadcast_providers provider

          {
            booking_code: event.hashid,
            customer_code: customer.code,
            provider_code: provider.code,
            starts_at: event.starts_at.iso8601,
            ends_at: event.ends_at.iso8601,
            summary: "Booked #{customer.full_name} with #{provider.full_name} for #{event.schedule}"
          }
        rescue ActiveRecord::RecordInvalid => e
          {error: "invalid", message: e.message}
        end

        private

        def parse_datetime(value)
          Time.zone.parse(value)
        rescue ArgumentError, TypeError
          nil
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify pass**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent/tools/book_appointment_spec.rb
```

Expected: all PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
rtk proxy with-rvm bundle exec rubocop app/domains/assistant/services/booking_agent/tools/book_appointment.rb spec/domains/assistant/booking_agent/tools/book_appointment_spec.rb
rtk git add app/domains/assistant/services/booking_agent/tools/book_appointment.rb spec/domains/assistant/booking_agent/tools/book_appointment_spec.rb
rtk git commit -m "✨ Add BookAppointment booking tool"
```

---

### Task 3: Tool — `ListAvailableSlots`

**Files:**
- Create: `app/domains/assistant/services/booking_agent/tools/list_available_slots.rb`
- Test: `spec/domains/assistant/booking_agent/tools/list_available_slots_spec.rb` (new)

**Interfaces:**
- Consumes: `Provider::Profile#working_hours`/`#events.booked_slot_availability` (existing).
- Produces: `Assistant::BookingAgent::Tools::ListAvailableSlots` (`read? = true`), `#execute(provider_code:, date:)` → `{provider_code:, date:, slots: [iso8601, ...]}` or `{error: ...}`.

- [ ] **Step 1: Write the failing tests**

Create `spec/domains/assistant/booking_agent/tools/list_available_slots_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent::Tools::ListAvailableSlots do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
  end

  describe "#execute" do
    let!(:alice)  { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday)  { Date.current.next_occurring(:monday) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 12, slots: 1)
    end

    it "returns every open hourly slot within the working hour block" do
      result = described_class.new.execute(provider_code: alice.code, date: monday.iso8601)

      expect(result[:provider_code]).to eq(alice.code)
      expect(result[:date]).to eq(monday.iso8601)
      expect(result[:slots]).to eq(
        [9, 10, 11].map { |h| monday.in_time_zone.change(hour: h).iso8601 }
      )
    end

    it "excludes a slot already at capacity" do
      Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: 10))

      result = described_class.new.execute(provider_code: alice.code, date: monday.iso8601)

      expect(result[:slots]).not_to include(monday.in_time_zone.change(hour: 10).iso8601)
      expect(result[:slots]).to include(monday.in_time_zone.change(hour: 9).iso8601)
    end

    it "returns provider_not_found for an unknown provider_code" do
      result = described_class.new.execute(provider_code: "PZZZZZ", date: monday.iso8601)
      expect(result).to include(error: "provider_not_found")
    end

    it "returns invalid_date for an unparseable date" do
      result = described_class.new.execute(provider_code: alice.code, date: "not a date")
      expect(result).to include(error: "invalid_date")
    end

    it "returns no_working_hours when the provider has none on that weekday" do
      tuesday = monday + 1.day
      result = described_class.new.execute(provider_code: alice.code, date: tuesday.iso8601)
      expect(result).to include(error: "no_working_hours")
    end

    it "returns no_slots_available when every hour is at capacity" do
      [9, 10, 11].each do |h|
        Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: h))
      end

      result = described_class.new.execute(provider_code: alice.code, date: monday.iso8601)
      expect(result).to include(error: "no_slots_available")
    end
  end
end
```

- [ ] **Step 2: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent/tools/list_available_slots_spec.rb
```

Expected: FAIL — `uninitialized constant`.

- [ ] **Step 3: Create the tool**

```ruby
# frozen_string_literal: true

module Assistant
  class BookingAgent
    module Tools
      class ListAvailableSlots < Assistant::Tools::Base
        description "List open appointment slots for a provider on a given date. " \
                    "Use before book_appointment when no specific time was named."
        param :provider_code, type: :string, required: true, desc: "Provider code (e.g. PABC1)"
        param :date, type: :string, required: true, desc: "ISO8601 date to check (e.g. 2026-07-14)"

        def self.read?  = true
        def self.write? = false

        def execute(provider_code:, date:)
          provider = Provider::Profile.find_by(code: provider_code)
          return {error: "provider_not_found"} unless provider

          parsed_date = parse_date(date)
          return {error: "invalid_date"} unless parsed_date

          working_hours = provider.working_hours.where(wday: parsed_date.wday)
          return {error: "no_working_hours", date: parsed_date.iso8601} if working_hours.none?

          slots = working_hours.flat_map { |wh| open_slots_for(provider, parsed_date, wh) }
          return {error: "no_slots_available", date: parsed_date.iso8601} if slots.empty?

          {provider_code: provider.code, date: parsed_date.iso8601, slots: slots.first(10)}
        end

        private

        def parse_date(value)
          Date.parse(value)
        rescue ArgumentError, TypeError
          nil
        end

        def open_slots_for(provider, date, working_hour)
          (working_hour.opening...working_hour.closing).filter_map do |hour|
            candidate = date.in_time_zone.change(hour: hour)
            candidate.iso8601 if provider.events.booked_slot_availability(candidate).success?
          end
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify pass**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent/tools/list_available_slots_spec.rb
```

Expected: all PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
rtk proxy with-rvm bundle exec rubocop app/domains/assistant/services/booking_agent/tools/list_available_slots.rb spec/domains/assistant/booking_agent/tools/list_available_slots_spec.rb
rtk git add app/domains/assistant/services/booking_agent/tools/list_available_slots.rb spec/domains/assistant/booking_agent/tools/list_available_slots_spec.rb
rtk git commit -m "✨ Add ListAvailableSlots booking tool"
```

---

### Task 4: Tool — `ListBookings`

**Files:**
- Create: `app/domains/assistant/services/booking_agent/tools/list_bookings.rb`
- Test: `spec/domains/assistant/booking_agent/tools/list_bookings_spec.rb` (new)

**Interfaces:**
- Consumes: `Calendar::Event` (existing scopes/attrs: `hashid`, `customer_code`, `customer_full_name`, `pro_code`, `pro_full_name`, `schedule`, `service`), Task 1's `:tentative_booking` factory trait.
- Produces: `Assistant::BookingAgent::Tools::ListBookings` (`read? = true`), `#execute(customer_code: nil, provider_code: nil, status: nil)` → `{bookings: [...], total:}` or `{error: ...}`.

- [ ] **Step 1: Write the failing tests**

Create `spec/domains/assistant/booking_agent/tools/list_bookings_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent::Tools::ListBookings do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
  end

  describe "#execute" do
    let!(:carl)  { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    let!(:booking) do
      Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
    end

    it "returns not_found for an unknown customer_code" do
      result = described_class.new.execute(customer_code: "CZZZZZ")
      expect(result).to include(error: "not_found")
    end

    it "returns provider_not_found for an unknown provider_code" do
      result = described_class.new.execute(provider_code: "PZZZZZ")
      expect(result).to include(error: "provider_not_found")
    end

    it "returns missing_filter when neither code is given" do
      result = described_class.new.execute
      expect(result).to include(error: "missing_filter")
    end

    it "lists a customer's bookings" do
      result = described_class.new.execute(customer_code: carl.code)

      expect(result[:total]).to eq(1)
      expect(result[:bookings].first).to include(
        booking_code: booking.hashid,
        customer_code: carl.code,
        provider_code: alice.code,
        status: "tentative"
      )
    end

    it "lists a provider's bookings" do
      result = described_class.new.execute(provider_code: alice.code)
      expect(result[:bookings].map { |b| b[:booking_code] }).to include(booking.hashid)
    end

    it "filters by status" do
      booking.status_cancelled!
      result = described_class.new.execute(customer_code: carl.code, status: "cancelled")

      expect(result[:bookings].map { |b| b[:booking_code] }).to eq([booking.hashid])
    end

    it "returns invalid_status for an unrecognized status filter" do
      result = described_class.new.execute(customer_code: carl.code, status: "bogus")
      expect(result).to include(error: "invalid_status")
    end

    it "returns no_bookings_found when the customer has none" do
      other = create(:customer_record)
      result = described_class.new.execute(customer_code: other.code)
      expect(result).to include(error: "no_bookings_found")
    end
  end
end
```

- [ ] **Step 2: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent/tools/list_bookings_spec.rb
```

Expected: FAIL — `uninitialized constant`.

- [ ] **Step 3: Create the tool**

```ruby
# frozen_string_literal: true

module Assistant
  class BookingAgent
    module Tools
      class ListBookings < Assistant::Tools::Base
        description "List a customer's and/or provider's bookings — past, current, or " \
                    "future. Provide at least one of customer_code/provider_code."
        param :customer_code, type: :string, required: false, desc: "Customer code (e.g. CABC1)"
        param :provider_code, type: :string, required: false, desc: "Provider code (e.g. PABC1)"
        param :status,
          type: :string,
          required: false,
          desc: "Filter by status: tentative, upcoming, in_session, occured, or cancelled. Omit for all."

        def self.read?  = true
        def self.write? = false

        def execute(customer_code: nil, provider_code: nil, status: nil)
          return {error: "missing_filter"} if customer_code.blank? && provider_code.blank?
          return {error: "invalid_status"} if status.present? && Calendar::Event.statuses.exclude?(status)

          customer = find_customer_code(customer_code) if customer_code.present?
          return {error: "not_found"} if customer_code.present? && customer.nil?

          provider = Provider::Profile.find_by(code: provider_code) if provider_code.present?
          return {error: "provider_not_found"} if provider_code.present? && provider.nil?

          events = scoped_events(customer, provider, status)
          return {error: "no_bookings_found"} if events.empty?

          {bookings: events.map { |e| payload(e) }, total: events.size}
        end

        private

        def scoped_events(customer, provider, status)
          scope = Calendar::Event.order(starts_at: :desc)
          scope = scope.where(customer: customer) if customer
          scope = scope.where(owner: provider) if provider
          scope = scope.where(status: status) if status.present?
          scope.limit(10).to_a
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
end
```

- [ ] **Step 4: Run to verify pass**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent/tools/list_bookings_spec.rb
```

Expected: all PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
rtk proxy with-rvm bundle exec rubocop app/domains/assistant/services/booking_agent/tools/list_bookings.rb spec/domains/assistant/booking_agent/tools/list_bookings_spec.rb
rtk git add app/domains/assistant/services/booking_agent/tools/list_bookings.rb spec/domains/assistant/booking_agent/tools/list_bookings_spec.rb
rtk git commit -m "✨ Add ListBookings booking tool"
```

---

### Task 5: Tool — `CancelBooking`

**Files:**
- Create: `app/domains/assistant/services/booking_agent/tools/cancel_booking.rb`
- Test: `spec/domains/assistant/booking_agent/tools/cancel_booking_spec.rb` (new)

**Interfaces:**
- Consumes: `Calendar::Event.find_by_hashid`, `#status_cancelled!`.
- Produces: `Assistant::BookingAgent::Tools::CancelBooking` (`read? = false`, `write? = true`, `trusted? = false`), `#execute(booking_code:)` → `{booking_code:, customer_code:, summary:}` or `{error: ...}`.

- [ ] **Step 1: Write the failing tests**

Create `spec/domains/assistant/booking_agent/tools/cancel_booking_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent::Tools::CancelBooking do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class.trusted?).to be false }
  end

  describe "#execute" do
    let!(:carl)  { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    let!(:booking) do
      Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
    end

    it "cancels a tentative booking" do
      described_class.new.execute(booking_code: booking.hashid)
      expect(booking.reload).to be_status_cancelled
    end

    it "returns booking_code, customer_code, summary" do
      result = described_class.new.execute(booking_code: booking.hashid)

      expect(result[:booking_code]).to eq(booking.hashid)
      expect(result[:customer_code]).to eq(carl.code)
      expect(result[:summary]).to match(/Carl Booking/)
    end

    it "returns not_found for an unknown booking_code" do
      result = described_class.new.execute(booking_code: "QZZZZZ")
      expect(result).to include(error: "not_found")
    end

    it "returns not_cancellable for a non-tentative booking (e.g. already cancelled)" do
      booking.status_cancelled!
      result = described_class.new.execute(booking_code: booking.hashid)

      expect(result[:error]).to eq("not_cancellable")
      expect(result[:current_status]).to eq("cancelled")
    end
  end
end
```

- [ ] **Step 2: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent/tools/cancel_booking_spec.rb
```

Expected: FAIL — `uninitialized constant`.

- [ ] **Step 3: Create the tool**

```ruby
# frozen_string_literal: true

module Assistant
  class BookingAgent
    module Tools
      class CancelBooking < Assistant::Tools::Base
        description "Cancel a customer's future booking. ALWAYS confirm with the user."
        param :booking_code, type: :string, required: true, desc: "Booking code (e.g. Qabc123)"

        def self.read?    = false
        def self.write?   = true
        def self.trusted? = false

        def execute(booking_code:)
          event = find_booking(booking_code)
          return {error: "not_found"} unless event
          return {error: "not_cancellable", current_status: event.status.to_s} unless event.status_tentative?

          event.status_cancelled!
          broadcast_customers event.customer if event.customer
          broadcast_providers event.owner if event.owner.is_a?(Provider::Profile)

          {
            booking_code: event.hashid,
            customer_code: event.customer_code,
            summary: "Cancelled #{event.customer_full_name}'s booking for #{event.schedule}"
          }
        end

        private

        def find_booking(booking_code)
          result = Calendar::Event.find_by_hashid(booking_code)
          result.is_a?(Array) ? nil : result
        rescue ActiveRecord::RecordNotFound, Hashids::InputError
          nil
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify pass**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent/tools/cancel_booking_spec.rb
```

Expected: all PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
rtk proxy with-rvm bundle exec rubocop app/domains/assistant/services/booking_agent/tools/cancel_booking.rb spec/domains/assistant/booking_agent/tools/cancel_booking_spec.rb
rtk git add app/domains/assistant/services/booking_agent/tools/cancel_booking.rb spec/domains/assistant/booking_agent/tools/cancel_booking_spec.rb
rtk git commit -m "✨ Add CancelBooking booking tool"
```

---

### Task 6: Tool — `RescheduleBooking`

**Files:**
- Create: `app/domains/assistant/services/booking_agent/tools/reschedule_booking.rb`
- Test: `spec/domains/assistant/booking_agent/tools/reschedule_booking_spec.rb` (new)

**Interfaces:**
- Consumes: `Calendar::Event.find_by_hashid`, `:book` validation context (Task 1).
- Produces: `Assistant::BookingAgent::Tools::RescheduleBooking` (`read? = false`, `write? = true`, `trusted? = false`), `#execute(booking_code:, starts_at:, duration_minutes: nil)` → `{booking_code:, starts_at:, ends_at:, summary:}` or `{error: ...}`.

- [ ] **Step 1: Write the failing tests**

Create `spec/domains/assistant/booking_agent/tools/reschedule_booking_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent::Tools::RescheduleBooking do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class.trusted?).to be false }
  end

  describe "#execute" do
    let!(:carl)     { create(:customer_record, name: "Carl Booking") }
    let!(:alice)    { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday)    { Date.current.next_occurring(:monday) }
    let(:new_time)  { monday.in_time_zone.change(hour: 14) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
    end

    let!(:booking) do
      Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
    end

    it "moves the booking to the new time, keeping the original duration" do
      described_class.new.execute(booking_code: booking.hashid, starts_at: new_time.iso8601)

      booking.reload
      expect(booking.starts_at).to eq(new_time)
      expect(booking.ends_at).to eq(new_time + 1.hour)
    end

    it "accepts a new duration_minutes" do
      described_class.new.execute(booking_code: booking.hashid, starts_at: new_time.iso8601, duration_minutes: 30)

      expect(booking.reload.ends_at).to eq(new_time + 30.minutes)
    end

    it "returns booking_code, starts_at, ends_at, summary" do
      result = described_class.new.execute(booking_code: booking.hashid, starts_at: new_time.iso8601)

      expect(result[:booking_code]).to eq(booking.hashid)
      expect(result[:starts_at]).to eq(new_time.iso8601)
      expect(result[:summary]).to match(/Carl Booking/)
    end

    it "returns not_found for an unknown booking_code" do
      result = described_class.new.execute(booking_code: "QZZZZZ", starts_at: new_time.iso8601)
      expect(result).to include(error: "not_found")
    end

    it "returns not_reschedulable for a non-tentative booking" do
      booking.status_cancelled!
      result = described_class.new.execute(booking_code: booking.hashid, starts_at: new_time.iso8601)

      expect(result[:error]).to eq("not_reschedulable")
      expect(result[:current_status]).to eq("cancelled")
    end

    it "returns invalid_datetime for an unparseable starts_at" do
      result = described_class.new.execute(booking_code: booking.hashid, starts_at: "not a date")
      expect(result).to include(error: "invalid_datetime")
    end

    it "returns a structured invalid error when the new slot is at capacity" do
      other_customer = create(:customer_record)
      Calendar::Event.book!(customer: other_customer, provider: alice, starts_at: new_time)

      result = described_class.new.execute(booking_code: booking.hashid, starts_at: new_time.iso8601)

      expect(result[:error]).to eq("invalid")
      expect(result[:message]).to be_present
    end
  end
end
```

- [ ] **Step 2: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent/tools/reschedule_booking_spec.rb
```

Expected: FAIL — `uninitialized constant`.

- [ ] **Step 3: Create the tool**

```ruby
# frozen_string_literal: true

module Assistant
  class BookingAgent
    module Tools
      class RescheduleBooking < Assistant::Tools::Base
        description "Move an existing booking to a new date/time. Re-checks availability " \
                    "at the new time. ALWAYS confirm with the user."
        param :booking_code, type: :string, required: true, desc: "Booking code (e.g. Qabc123)"
        param :starts_at,
          type: :string,
          required: true,
          desc: "New ISO8601 date-time for the appointment (e.g. 2026-07-15T10:00:00+08:00)"
        param :duration_minutes,
          type: :integer,
          required: false,
          desc: "New appointment length in minutes. Omit to keep the current duration."

        def self.read?    = false
        def self.write?   = true
        def self.trusted? = false

        def execute(booking_code:, starts_at:, duration_minutes: nil)
          event = find_booking(booking_code)
          return {error: "not_found"} unless event
          return {error: "not_reschedulable", current_status: event.status.to_s} unless event.status_tentative?

          parsed_starts_at = parse_datetime(starts_at)
          return {error: "invalid_datetime"} unless parsed_starts_at

          new_duration_minutes = duration_minutes || (event.duration / 60)
          event.starts_at = parsed_starts_at
          event.ends_at    = parsed_starts_at + new_duration_minutes.minutes
          event.save!(context: :book)

          broadcast_customers event.customer if event.customer
          broadcast_providers event.owner if event.owner.is_a?(Provider::Profile)

          {
            booking_code: event.hashid,
            starts_at: event.starts_at.iso8601,
            ends_at: event.ends_at.iso8601,
            summary: "Rescheduled #{event.customer_full_name}'s booking to #{event.schedule}"
          }
        rescue ActiveRecord::RecordInvalid => e
          {error: "invalid", message: e.message}
        end

        private

        def find_booking(booking_code)
          result = Calendar::Event.find_by_hashid(booking_code)
          result.is_a?(Array) ? nil : result
        rescue ActiveRecord::RecordNotFound, Hashids::InputError
          nil
        end

        def parse_datetime(value)
          Time.zone.parse(value)
        rescue ArgumentError, TypeError
          nil
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify pass**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent/tools/reschedule_booking_spec.rb
```

Expected: all PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
rtk proxy with-rvm bundle exec rubocop app/domains/assistant/services/booking_agent/tools/reschedule_booking.rb spec/domains/assistant/booking_agent/tools/reschedule_booking_spec.rb
rtk git add app/domains/assistant/services/booking_agent/tools/reschedule_booking.rb spec/domains/assistant/booking_agent/tools/reschedule_booking_spec.rb
rtk git commit -m "✨ Add RescheduleBooking booking tool"
```

---

### Task 7: `Assistant::BookingAgent` — agent, step schema, step agent, prompt

**Files:**
- Create: `app/domains/assistant/services/booking_agent.rb`
- Create: `app/domains/assistant/services/booking_agent/step_schema.rb`
- Create: `app/domains/assistant/services/booking_agent/step_agent.rb`
- Create: `app/domains/assistant/services/booking_agent/prompt.rb`
- Test: `spec/domains/assistant/booking_agent_spec.rb` (new)

**Interfaces:**
- Consumes: Tasks 2-6's 5 tools; `Assistant::ReactAgent`'s subclass-configuration surface (`toolbox`/`delegates`/`step_agent`/`elicitation`/`description` class methods, `#delegate_call`, `depth`/`root_chat` options — all already implemented); `Assistant::ReactAgent::Prompt.tool_descriptions(toolbox)` (already parameterized).
- Produces: `Assistant::BookingAgent < Assistant::ReactAgent` with its own `TOOLBOX`/`DELEGATES = {}`/`DESCRIPTION`/`ELICITATION`; `Assistant::BookingAgent::StepSchema`, `::StepAgent`, `::Prompt.build`.

- [ ] **Step 1: Write the failing tests**

Create `spec/domains/assistant/booking_agent_spec.rb`. This reuses the exact deterministic-harness conventions already proven in `spec/domains/assistant/react_agent/delegates_spec.rb` (`stub_asks`, `step_response`, `final_answer_response`), but drives `Assistant::BookingAgent` directly (not through the root) with its REAL toolbox — proving the agent's own ReAct loop end-to-end against real DB records:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent do
  let(:chat) { create(:assistant_chat) }

  def call_agent(message)
    described_class.new(chat: chat).call(message: message)
    chat.reload.messages.where(role: "assistant").last.content
  end

  def step_response(action, input)
    instance_double(
      "RubyLLM::Message",
      content: {"thought" => "next", "action" => action, "action_input" => input.to_json, "answer" => ""}
    )
  end

  def final_answer_response(text)
    instance_double(
      "RubyLLM::Message",
      content: {"thought" => "", "action" => "final_answer", "action_input" => "", "answer" => text}
    )
  end

  def stub_asks(*responses)
    queue = responses.flatten
    allow_any_instance_of(Assistant::Chat).to receive(:ask) { queue.shift }
  end

  describe "class configuration" do
    it "scopes its own toolbox to the 5 booking tools" do
      expect(described_class.toolbox.keys).to contain_exactly(
        :book_appointment, :list_available_slots, :list_bookings, :cancel_booking, :reschedule_booking
      )
    end

    it "has no further delegates (a leaf specialist)" do
      expect(described_class.delegates).to eq({})
    end

    it "derives its own action list" do
      expect(described_class.actions).to eq(
        %w[book_appointment list_available_slots list_bookings cancel_booking reschedule_booking final_answer]
      )
    end
  end

  describe "the ReAct loop with real tools" do
    let!(:carl)  { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
    end

    it "books an appointment end to end" do
      starts_at = monday.in_time_zone.change(hour: 10)
      stub_asks(
        step_response("book_appointment", {customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601}),
        final_answer_response("Booked it.")
      )

      reply = JSON.parse(call_agent("book Carl with Alice next Monday at 10am"))

      expect(reply).to eq("status" => "done", "message" => "Booked it.")
      expect(Calendar::Event.where(customer: carl, owner: alice)).to be_present
    end

    it "retries with a different time after a slot-conflict observation" do
      starts_at = monday.in_time_zone.change(hour: 10)
      Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: starts_at)

      prompts = []
      allow_any_instance_of(Assistant::Chat).to receive(:ask) do |_instance, prompt|
        prompts << prompt
        [
          step_response("book_appointment", {customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601}),
          step_response("book_appointment", {customer_code: carl.code, provider_code: alice.code, starts_at: (starts_at + 1.hour).iso8601}),
          final_answer_response("Booked at 11am instead.")
        ].shift
      end

      reply = JSON.parse(call_agent("book Carl with Alice next Monday at 10am"))

      expect(reply).to eq("status" => "done", "message" => "Booked at 11am instead.")
      expect(prompts.last).to include("Observation:")
      expect(Calendar::Event.where(customer: carl, owner: alice)).to be_present
    end

    it "lists a customer's bookings" do
      booking = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
      stub_asks(
        step_response("list_bookings", {customer_code: carl.code}),
        final_answer_response("You have one booking with Alice.")
      )

      reply = JSON.parse(call_agent("what bookings does Carl have?"))

      expect(reply).to eq("status" => "done", "message" => "You have one booking with Alice.")
      expect(booking.reload).to be_status_tentative
    end

    it "cancels a booking after staff confirms" do
      booking = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
      stub_asks(
        step_response("cancel_booking", {booking_code: booking.hashid}),
        final_answer_response("Cancelled.")
      )

      reply1 = JSON.parse(call_agent("cancel Carl's booking #{booking.hashid}"))
      expect(reply1["status"]).to eq("confirmation")
      expect(booking.reload).to be_status_tentative

      reply2 = JSON.parse(call_agent("yes"))
      expect(reply2).to eq("status" => "done", "message" => "Cancelled.")
      expect(booking.reload).to be_status_cancelled
    end

    it "does not cancel when staff declines" do
      booking = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
      stub_asks(
        step_response("cancel_booking", {booking_code: booking.hashid}),
        final_answer_response("Okay, keeping the booking.")
      )

      call_agent("cancel Carl's booking #{booking.hashid}")
      reply = JSON.parse(call_agent("no"))

      expect(reply["message"]).to eq("Okay, keeping the booking.")
      expect(booking.reload).to be_status_tentative
    end

    it "reschedules a booking after staff confirms" do
      booking = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
      new_time = monday.in_time_zone.change(hour: 14)
      stub_asks(
        step_response("reschedule_booking", {booking_code: booking.hashid, starts_at: new_time.iso8601}),
        final_answer_response("Rescheduled.")
      )

      call_agent("move Carl's booking #{booking.hashid} to 2pm")
      reply = JSON.parse(call_agent("yes"))

      expect(reply).to eq("status" => "done", "message" => "Rescheduled.")
      expect(booking.reload.starts_at).to eq(new_time)
    end
  end
end
```

- [ ] **Step 2: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent_spec.rb
```

Expected: FAIL — `uninitialized constant Assistant::BookingAgent`.

- [ ] **Step 3: Create `app/domains/assistant/services/booking_agent.rb`**

```ruby
# frozen_string_literal: true

module Assistant
  # Recursive agent delegate (see docs/assistant/react-agent-feature.md §11.3)
  # scheduling/listing/cancelling/rescheduling a customer's future
  # appointment — registered under `ask_booking` in ReactAgent::DELEGATES.
  # A leaf specialist: DELEGATES is empty, so it never recurses further.
  class BookingAgent < ReactAgent
    TOOLBOX = {
      book_appointment: Tools::BookAppointment,
      list_available_slots: Tools::ListAvailableSlots,
      list_bookings: Tools::ListBookings,
      cancel_booking: Tools::CancelBooking,
      reschedule_booking: Tools::RescheduleBooking
    }.freeze
    DELEGATES = {}.freeze

    DESCRIPTION = <<~DESC.freeze
      Delegate to the booking specialist to schedule, view, cancel, or
      reschedule a customer's future appointment (not today's walk-in queue —
      that stays on your own queue_customer/start_queued_session tools).
      Arguments: query: string — the booking request, in natural language.
    DESC

    ELICITATION = <<~ELICIT.freeze
      Example — delegating a future appointment request (free-text query, not structured args):
      Request: book Bob with Alice next Tuesday at 2pm
      {"thought": "A future date, not today's queue — delegate to booking.", "action": "ask_booking", "action_input": {"query": "Book Bob with Alice next Tuesday at 2pm"}, "answer": ""}
      Observation: {"message": "Booked — Bob with Alice, Tue Jul 14, 2:00 PM (Q8PZ8).", "status": "done"}
      {"thought": "Booking confirmed.", "action": "final_answer", "action_input": "", "answer": "Booked Bob with Alice for Tue Jul 14 at 2:00 PM (Q8PZ8)."}
    ELICIT

    class << self
      def toolbox     = TOOLBOX
      def delegates   = DELEGATES
      def step_agent  = StepAgent
      def elicitation = ELICITATION
    end
  end
end
```

- [ ] **Step 4: Create `app/domains/assistant/services/booking_agent/step_schema.rb`**

```ruby
# frozen_string_literal: true

module Assistant
  class BookingAgent
    # Structured output for BookingAgent's own reasoning loop — a distinct
    # schema from ReactAgent::StepSchema, whose `enum:` is hardcoded to the
    # root's own action list (see react_agent/step_schema.rb).
    class StepSchema < RubyLLM::Schema
      string :thought, description: "Your reasoning about what to do next"
      string :action,
        enum: BookingAgent.actions,
        description: "The tool to call next, or final_answer when done"
      string :action_input,
        description: 'Tool arguments as a JSON object string, e.g. {"customer_code": "CABC1"}. Empty string for final_answer.'
      string :answer,
        description: "The reply to the staff member. Empty string unless action is final_answer."
    end
  end
end
```

- [ ] **Step 5: Create `app/domains/assistant/services/booking_agent/step_agent.rb`**

```ruby
# frozen_string_literal: true

module Assistant
  class BookingAgent
    class StepAgent < RubyLLM::Agent
      include BaseAgent

      chat_model Chat
      temperature 0.2

      model ReactAgent::MODEL, provider: ReactAgent::PROVIDER, assume_model_exists: true

      schema StepSchema

      instructions do
        Prompt.build
      end
    end
  end
end
```

- [ ] **Step 6: Create `app/domains/assistant/services/booking_agent/prompt.rb`**

```ruby
# frozen_string_literal: true

module Assistant
  class BookingAgent
    module Prompt
      module_function

      def build
        <<~PROMPT
          You are the booking specialist for Care Connect, handling a customer's
          future appointments (not today's walk-in queue). You solve requests
          step by step using the ReAct pattern: reason about what to do, act with
          ONE tool, observe the result, repeat. When you have everything you
          need, finish.

          Requests arrive as "Request: …" messages; tool results come back to you
          as "Observation: …" messages. You never call tools directly — you name
          the action, the system executes it and returns the observation.

          ## Output contract (every turn)

          Return exactly one step via structured output:
          - thought:       your reasoning about what to do next
          - action:        one of #{BookingAgent.actions.join(", ")}
          - action_input:  the tool arguments as a JSON object string
                           (empty string when action is final_answer)
          - answer:        empty string, UNTIL action is final_answer — then the
                           reply to the staff member

          ## Tools

          #{Assistant::ReactAgent::Prompt.tool_descriptions(BookingAgent.toolbox)}

          ## Code identification

          Codes in a message are prefixed with #. Strip the # to get the raw code.
            C     → customer (e.g. #C9Q3X  → customer_code argument)
            P     → provider (e.g. #P9N1Q  → provider_code argument)
            Q     → booking  (e.g. #Qabc123 → booking_code argument for cancel/reschedule)

          You have no customer/provider lookup tools of your own — the calling
          agent already resolved names to codes before delegating to you. If a
          request names someone without a code, finish and ask for the code
          instead of guessing one.

          ## Worked examples

          Example — booking a specific time that conflicts, then retrying:
          Request: Book Bob (CAAA1) with Alice (P9N1Q) next Tuesday at 9am
          {"thought": "Try the requested time first.", "action": "book_appointment", "action_input": {"customer_code": "CAAA1", "provider_code": "P9N1Q", "starts_at": "2026-07-14T09:00:00+08:00"}, "answer": ""}
          Observation: {"error": "invalid", "message": "Starts at schedule slot 9am - 5pm reached 1 limit"}
          {"thought": "That slot is full — check what else is open that day.", "action": "list_available_slots", "action_input": {"provider_code": "P9N1Q", "date": "2026-07-14"}, "answer": ""}
          Observation: {"provider_code": "P9N1Q", "date": "2026-07-14", "slots": ["2026-07-14T10:00:00+08:00", "2026-07-14T11:00:00+08:00"]}
          {"thought": "Propose the next open time instead of guessing further.", "action": "final_answer", "action_input": "", "answer": "9am is full for Alice that day — the next open slots are 10am and 11am. Which works?"}

          Example — cancelling after confirmation:
          Request: cancel Bob's booking Q8PZ8
          {"thought": "Cancel is a gated write — name the booking, the system asks to confirm.", "action": "cancel_booking", "action_input": {"booking_code": "Q8PZ8"}, "answer": ""}
          Observation: {"status": "done", "message": "Cancelled Bob Reyes's booking for Tue Jul 14 9:00 AM."}
          {"thought": "Confirmed cancelled.", "action": "final_answer", "action_input": "", "answer": "Cancelled Bob's booking (Q8PZ8)."}

          ## Rules

          - ONE action per step. Never batch tool calls.
          - Confirmation for cancel/reschedule is handled deterministically
            outside your reasoning — never ask for it yourself.
          - Booking is additive and auto-executes — do not ask "shall I book it?"
            before calling book_appointment; just call it.
          - If an observation contains an `error` key, do not blindly retry the
            same input — check list_available_slots or ask the staff for a
            different time.
          - Finish as soon as you can answer. Keep the final answer under 3
            sentences, lead with the outcome, and use the booking code when
            available.
        PROMPT
      end
    end
  end
end
```

- [ ] **Step 7: Run to verify pass**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/booking_agent_spec.rb
```

Expected: all PASS.

- [ ] **Step 8: Rubocop + commit**

```bash
rtk proxy with-rvm bundle exec rubocop app/domains/assistant/services/booking_agent.rb app/domains/assistant/services/booking_agent/step_schema.rb app/domains/assistant/services/booking_agent/step_agent.rb app/domains/assistant/services/booking_agent/prompt.rb spec/domains/assistant/booking_agent_spec.rb
rtk git add app/domains/assistant/services/booking_agent.rb app/domains/assistant/services/booking_agent/step_schema.rb app/domains/assistant/services/booking_agent/step_agent.rb app/domains/assistant/services/booking_agent/prompt.rb spec/domains/assistant/booking_agent_spec.rb
rtk git commit -m "✨ Add Assistant::BookingAgent — a recursive booking specialist delegate"
```

---

### Task 8: Root registration, docs, and full verification

**Files:**
- Modify: `app/domains/assistant/services/react_agent.rb`
- Modify: `spec/domains/assistant/react_agent/delegates_spec.rb`
- Modify: `docs/assistant/react-agent-feature.md`
- Modify: `app/domains/assistant/ARCHITECTURE.md`
- Cassettes: `spec/cassettes/features/assistant/react_*.yml` (re-record only the ones enumerated in Step 5)

**Interfaces:**
- Consumes: Task 7's `Assistant::BookingAgent`.
- Produces: `Assistant::ReactAgent::DELEGATES` including `ask_booking: BookingAgent`.

- [ ] **Step 1: Write the failing test** (append to `spec/domains/assistant/react_agent/delegates_spec.rb`, inside the `"DELEGATES registry"` describe block)

```ruby
    it "maps ask_booking to Assistant::BookingAgent" do
      expect(Assistant::ReactAgent::DELEGATES[:ask_booking]).to eq(Assistant::BookingAgent)
    end
```

And append a new describe block (top level, alongside `"Prompt.delegate_descriptions"`):

```ruby
  describe "ask_booking prompt wiring" do
    it "renders a ### ask_booking section from BookingAgent's DESCRIPTION" do
      section = Assistant::ReactAgent::Prompt.delegate_descriptions

      expect(section).to include("### ask_booking")
      expect(section).to include("Delegate to the booking specialist")
    end

    it "carries BookingAgent's worked example in the root prompt" do
      expect(Assistant::ReactAgent::Prompt.build).to include("ask_booking")
        .and include("A future date, not today's queue")
    end
  end
```

- [ ] **Step 2: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb
```

Expected: FAIL — `ask_booking` key not present in `DELEGATES`.

- [ ] **Step 3: Register `ask_booking` in the root**

In `app/domains/assistant/services/react_agent.rb`, replace:

```ruby
    DELEGATES = {ask_desk: Delegates::Desk}.freeze
```

with:

```ruby
    DELEGATES = {ask_desk: Delegates::Desk, ask_booking: BookingAgent}.freeze
```

- [ ] **Step 4: Run to verify pass**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb spec/domains/assistant/booking_agent_spec.rb
```

Expected: all PASS.

- [ ] **Step 5: Re-record affected root-prompt VCR cassettes**

Registering `ask_booking` changes `Assistant::ReactAgent::Prompt.build`'s output (new `### ask_booking` section + worked example), which is sent as part of the request body to the live LLM. `spec/support/vcr.rb` matches cassette requests on `%i[method uri body]`, so every cassette recorded against the OLD root prompt will now fail to match. This affects only examples that exercise the ROOT agent's own `StepAgent` live (not the deterministic/stubbed-`ask` examples, which bypass VCR entirely) — in `spec/domains/assistant/react_agent_flows_spec.rb`, that's the cassette-tagged examples (`react_update_confirm_yes`, `react_update_confirm_no`, `react_lookup_phone`, `react_queue_only`) plus the "Analytics via ask_desk end-to-end" describe block.

**This step requires live Mistral/DeepSeek API credentials** (`MISTRAL_API_KEY`/`DEEPSEEK_API_KEY` set in the environment) and makes real, billed API calls. If you don't have these, stop here and hand off to the user — do not skip cassette re-recording or alter cassette-matching config to work around it.

```bash
RERECORD_CASSETTES=1 bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb -e "react_update_confirm_yes" -e "react_update_confirm_no" -e "react_lookup_phone" -e "react_queue_only" -e "Analytics via ask_desk end-to-end"
```

Expected: the run re-records the named cassettes and all named examples PASS with the new (real) model responses — confirming the model still queues/updates/reports correctly with `ask_booking` now present as an option. Review the diffs on the re-recorded cassette files (`rtk git diff spec/cassettes/features/assistant/react_*.yml`) to confirm nothing beyond the expected prompt-body change (e.g. no leaked secrets — the existing `filter_sensitive_data` config already redacts `Authorization`/`X-Api-Key` headers).

- [ ] **Step 6: Run the full existing root flows spec to confirm no other regressions**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb
```

Expected: all PASS (deterministic examples were never affected; the 4 named cassettes + analytics block now pass against the re-recorded cassettes from Step 5).

- [ ] **Step 7: Update `docs/assistant/react-agent-feature.md`**

In §11 (delegate registry section), after the existing `### 11.2 The Desk delegate` subsection and before `### 11.3 Recursive agent delegates`, add:

```markdown
### 11.2a `BookingAgent` (recursive agent delegate example)

`Assistant::BookingAgent < Assistant::ReactAgent` — registered as `ask_booking`
— is the first live recursive agent delegate (Desk is self-contained; this is
a full nested ReAct loop). It schedules/lists/cancels/reschedules a
customer's future appointment (`Calendar::Event`, `status: :tentative`) via
its own 5-tool toolbox (`Assistant::BookingAgent::Tools::*`, kept out of the
shared `Assistant::Tools::*`/`ToolRegistry` namespace since that registry
also feeds Orchestrator's category classifier). `book_appointment` is
trusted (additive/reversible); `cancel_booking`/`reschedule_booking` are
gated (bubble a confirm-gate ask to staff exactly as documented in §11.4).
`DELEGATES = {}` — a leaf specialist, never recurses further. Its own
`StepSchema`/`StepAgent`/`Prompt` are separate from the root's (a subclass
cannot reuse `ReactAgent::StepSchema`, whose `enum:` is hardcoded to the
root's own action list).
```

Also update the §2 code map table, adding a row after the `delegation.rb` row:

```markdown
| `booking_agent.rb`, `booking_agent/*.rb` | `BookingAgent` — the first live recursive agent delegate (see §11.2a) | §11.2a |
```

- [ ] **Step 8: Update `app/domains/assistant/ARCHITECTURE.md`**

In the "See also" ReactAgent bullet, append one sentence after the existing `MAX_DEPTH = 2` mention:

```markdown
  The first live recursive delegate is `BookingAgent` (`ask_booking`),
  scheduling a customer's future appointments — see
  `docs/assistant/react-agent-feature.md` §11.2a.
```

- [ ] **Step 9: Full assistant suite + rubocop on all changed files**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant
```

Expected: green except any pre-existing known-flaky failures unrelated to this change (time-of-day/business-hours dependent tests documented elsewhere in the repo's progress notes, if any appear — confirm via `rtk git log`/prior task notes that they predate this work before treating them as acceptable).

```bash
rtk proxy with-rvm bundle exec rubocop \
  app/domains/assistant/services/react_agent.rb \
  app/domains/assistant/services/booking_agent.rb \
  app/domains/assistant/services/booking_agent/step_schema.rb \
  app/domains/assistant/services/booking_agent/step_agent.rb \
  app/domains/assistant/services/booking_agent/prompt.rb \
  app/domains/assistant/services/booking_agent/tools/book_appointment.rb \
  app/domains/assistant/services/booking_agent/tools/list_available_slots.rb \
  app/domains/assistant/services/booking_agent/tools/list_bookings.rb \
  app/domains/assistant/services/booking_agent/tools/cancel_booking.rb \
  app/domains/assistant/services/booking_agent/tools/reschedule_booking.rb \
  app/domains/calendar/models/event.rb \
  app/models/concerns/working_hour_schedule/blocked_schedule.rb \
  spec/domains/assistant/react_agent/delegates_spec.rb \
  spec/domains/assistant/booking_agent_spec.rb \
  spec/domains/assistant/booking_agent/tools/book_appointment_spec.rb \
  spec/domains/assistant/booking_agent/tools/list_available_slots_spec.rb \
  spec/domains/assistant/booking_agent/tools/list_bookings_spec.rb \
  spec/domains/assistant/booking_agent/tools/cancel_booking_spec.rb \
  spec/domains/assistant/booking_agent/tools/reschedule_booking_spec.rb \
  spec/models/calendar/event_book_spec.rb \
  spec/models/concerns/working_hour_schedule_spec.rb \
  spec/factories/calendar/events_factory.rb
```

Expected: no offenses.

- [ ] **Step 10: Refresh the knowledge graph**

```bash
graphify update .
```

- [ ] **Step 11: Commit**

```bash
rtk git add app/domains/assistant/services/react_agent.rb spec/domains/assistant/react_agent/delegates_spec.rb docs/assistant/react-agent-feature.md app/domains/assistant/ARCHITECTURE.md spec/cassettes/features/assistant/react_update_confirm_yes.yml spec/cassettes/features/assistant/react_update_confirm_no.yml spec/cassettes/features/assistant/react_lookup_phone.yml spec/cassettes/features/assistant/react_queue_only.yml
rtk git commit -m "✨ Register ask_booking in ReactAgent::DELEGATES; 📝 docs; 🧪 re-record affected cassettes"
```

(Adjust the cassette file list in the `git add` to whatever the analytics/ask_desk block's cassette path actually is — check `rtk git status` after Step 5 for the exact re-recorded filenames.)

---

## Self-review notes (spec → plan cross-check)

- `:book` validation context, `Event.book!`, date-aware uniqueness, and the `BlockedSchedule` per-date capacity fix (including its dedicated regression test) → Task 1.
- All 5 tools with their exact interfaces from the spec's table → Tasks 2-6.
- `BookingAgent` class + its own `StepSchema`/`StepAgent`/`Prompt`, worked examples, leaf-delegate (`DELEGATES = {}`) → Task 7.
- Root registration, root-prompt elicitation wiring, cassette re-recording (a real consequence of changing the root prompt, called out explicitly with the exact affected cassette names), docs → Task 8.
- Out of scope (unchanged from spec): inventory/product specialist, any booking frontend/UI, same-day check-in flow, recurring bookings, Orchestrator changes.
