# Booking Agent Command Templates Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the chat box quick-command templates for all 4 `BookingAgent` tools (book/cancel/reschedule/check-in a future appointment), including a live-availability popup date/time picker for book and reschedule that renders as a focusable, backspace-deletable chip.

**Architecture:** Backend: extract the existing duplicated slot-availability computation into one shared service, expose it over a new authenticated JSON endpoint. Frontend: 4 new templates in the existing `useCommandTemplates.js` slot-template system; the date/time slot's value stays plain text (matching every other slot) with a new sibling component rendering a visual chip overlay on top of it and a Catalyst `Popover` for picking a value — no new Lexical node type.

**Tech Stack:** Ruby on Rails, RSpec, Dry::Monads (backend); React 19, Lexical `^0.41.0`, `@tanstack/react-query ^5.91.3`, Headless UI `^2.2.10` (via the existing Catalyst `Popover`/`PopoverButton`/`PopoverPanel` wrapper), `dayjs ^1.11.20`, Jest + React Testing Library (frontend). No new npm/gem dependencies.

Design doc: `docs/superpowers/specs/2026-07-13-booking-agent-command-templates-design.md`

## Global Constraints

- No new database migrations or npm/gem dependencies anywhere in this plan.
- `book_appointment`/`reschedule_booking`'s `starts_at` must be written WITHOUT a UTC offset (`YYYY-MM-DDTHH:mm:ss`, no trailing `Z`/`+08:00`) — `BookingAgent`'s role prompt explicitly requires this; the system applies the business timezone itself.
- All 4 new templates live in `useCommandTemplates()`'s always-available `commandTemplates` tier, never the checked-in-cashier-only tier.
- No backend "starts_at must be in the future" validation — past-date/time exclusion is a picker-level UX guard only (explicitly decided in the design doc's Non-goals).
- No `duration_minutes` slot on the book template (tool defaults to 60 minutes).
- No transfer-booking template/tool — out of scope (design doc Non-goals).
- All Ruby commands are prefixed with `with-rvm` (this machine sources RVM via that wrapper).
- Run `with-rvm bundle exec rubocop <changed files>` at the end of every backend task. Run `npm run lint` (whole-project — `package.json`'s `lint` script globs `app/frontend/**/*.{js,jsx,ts,tsx}` with no per-file mode) at the end of every frontend task, and fix any offenses before committing.
- Every commit message is prefixed `✨` (feature), matching this repo's gitmoji convention, no `Co-Authored-By` trailer.

---

### Task 1: `Calendar::Event#to_string :chat` gains a `schedule` field

**Files:**
- Modify: `app/domains/calendar/models/event.rb:52-68`
- Create: `spec/domains/calendar/models/event_spec.rb`

**Interfaces:**
- Produces: `event.to_string_hash_chat` now includes a `"schedule"` string key (existing `#schedule` method, unchanged) alongside its existing keys (`position`, `queue_id`, `customer_full_name`, `customer_code`, `pro_code`, `pro_full_name`, `waiting_since`, `in_session_since`, `finished_at`, `service`, `session_duration`, `queue_status`, `updated_at`).

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/calendar/models/event_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::Event do
  describe "#to_string_hash_chat" do
    subject(:hash) { event.to_string_hash_chat }

    let(:carl)      { create(:customer_record, name: "Carl Booking") }
    let(:alice)     { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:starts_at) { Date.current.next_occurring(:monday).in_time_zone.change(hour: 10) }
    let(:event)     { Calendar::Event.book!(customer: carl, provider: alice, starts_at: starts_at) }

    it "includes a schedule key matching Event#schedule" do
      expect(hash.keys).to include("schedule")
      expect(hash["schedule"]).to eq(event.schedule)
    end

    it "still includes the pre-existing queue_status and customer_code keys" do
      expect(hash.keys).to include("queue_status", "customer_code")
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/calendar/models/event_spec.rb`
Expected: FAIL — `expected ["position", "queue_id", ...] to include "schedule"` (the key isn't in the attribute list yet).

- [ ] **Step 3: Add `:schedule` to the `to_string :chat` attribute list**

In `app/domains/calendar/models/event.rb`, change:

```ruby
    to_string :chat,
      locale: false,
      attributes: [
        :position,
        :queue_id,
        :customer_full_name,
        :customer_code,
        :pro_code,
        :pro_full_name,
        :waiting_since,
        :in_session_since,
        :finished_at,
        :service,
        :session_duration,
        :queue_status,
        :updated_at
      ]
```

to:

```ruby
    to_string :chat,
      locale: false,
      attributes: [
        :position,
        :queue_id,
        :customer_full_name,
        :customer_code,
        :pro_code,
        :pro_full_name,
        :waiting_since,
        :in_session_since,
        :finished_at,
        :service,
        :session_duration,
        :queue_status,
        :schedule,
        :updated_at
      ]
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/calendar/models/event_spec.rb`
Expected: PASS — 2 examples, 0 failures.

- [ ] **Step 5: Rubocop**

Run: `with-rvm bundle exec rubocop app/domains/calendar/models/event.rb spec/domains/calendar/models/event_spec.rb`
Expected: `no offenses detected`.

- [ ] **Step 6: Commit**

```bash
git add app/domains/calendar/models/event.rb spec/domains/calendar/models/event_spec.rb
git commit -m "$(cat <<'EOF'
✨ Add schedule to Calendar::Event's chat string representation

Lets the frontend disambiguate a customer's multiple tentative bookings
by date, not just name+code, when listing them as command-template options.
EOF
)"
```

---

### Task 2: Extract `WorkingHourSchedule::AvailableSlots`

**Files:**
- Create: `app/models/concerns/working_hour_schedule/available_slots.rb`
- Create: `spec/models/concerns/working_hour_schedule/available_slots_spec.rb`
- Modify: `app/domains/re_act/agents/tools/list_available_slots.rb`
- Modify: `app/domains/assistant/services/booking_agent/tools/list_available_slots.rb`

**Interfaces:**
- Produces: `WorkingHourSchedule::AvailableSlots.new(owner:, date:).call -> Array<String>` — ISO8601 datetime strings for every open hourly slot on `date` across all of `owner`'s working-hour blocks for that weekday (empty array if the owner has no working hours that weekday, or every hour is at capacity). `owner` is any `WorkingHourSchedule`-including record (here always a `Provider::Profile`); `date` is a `Date`.
- Consumes: `owner.working_hours` (existing association), `owner.events.booked_slot_availability(datetime)` (existing, from `WorkingHourSchedule` concern, `app/models/concerns/working_hour_schedule.rb`).

- [ ] **Step 1: Write the failing spec**

Create `spec/models/concerns/working_hour_schedule/available_slots_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe WorkingHourSchedule::AvailableSlots do
  let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
  let(:monday) { Date.current.next_occurring(:monday) }

  before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 12, slots: 1) }

  describe "#call" do
    it "returns every open hourly slot within the working hour block" do
      slots = described_class.new(owner: alice, date: monday).call
      expect(slots).to eq([9, 10, 11].map { |h| monday.in_time_zone.change(hour: h).iso8601 })
    end

    it "excludes a slot already at capacity" do
      Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: 10))

      slots = described_class.new(owner: alice, date: monday).call

      expect(slots).not_to include(monday.in_time_zone.change(hour: 10).iso8601)
    end

    it "returns an empty array when the owner has no working hours that weekday" do
      tuesday = monday + 1.day

      slots = described_class.new(owner: alice, date: tuesday).call

      expect(slots).to eq([])
    end

    it "returns an empty array when every hour is at capacity" do
      [9, 10, 11].each do |h|
        Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: h))
      end

      slots = described_class.new(owner: alice, date: monday).call

      expect(slots).to eq([])
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/models/concerns/working_hour_schedule/available_slots_spec.rb`
Expected: FAIL — `uninitialized constant WorkingHourSchedule::AvailableSlots`.

- [ ] **Step 3: Write the service**

Create `app/models/concerns/working_hour_schedule/available_slots.rb`:

```ruby
# frozen_string_literal: true

module WorkingHourSchedule
  # Shared computation behind the ReAct and legacy Assistant booking-agent
  # "list open slots for a provider on a date" tools, and the
  # API::Providers::AvailableSlotsController JSON endpoint. Hourly candidate
  # slots within the owner's working-hour blocks for that weekday, filtered
  # to open capacity via WorkingHourSchedule#booked_slot_availability.
  class AvailableSlots < ApplicationBase
    option :owner
    option :date

    def call
      working_hours = owner.working_hours.where(wday: date.wday)
      return [] if working_hours.none?

      working_hours.flat_map { |working_hour| open_slots_for(working_hour) }
    end

    private

    def open_slots_for(working_hour)
      (working_hour.opening...working_hour.closing).filter_map do |hour|
        candidate = date.in_time_zone.change(hour:)
        candidate.iso8601 if owner.events.booked_slot_availability(candidate).success?
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/models/concerns/working_hour_schedule/available_slots_spec.rb`
Expected: PASS — 4 examples, 0 failures.

- [ ] **Step 5: Update the ReAct tool to call the shared service**

In `app/domains/re_act/agents/tools/list_available_slots.rb`, change:

```ruby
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

to:

```ruby
      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, provider_code:, date:)
        provider = Provider::Profile.find_by(code: provider_code)
        return Failure[:tool_error, "no provider found for code '#{provider_code}'"] unless provider

        parsed_date = parse_date(date)
        return Failure[:tool_error, "'#{date}' is not a valid ISO8601 date"] unless parsed_date

        working_hours = provider.working_hours.where(wday: parsed_date.wday)
        return Failure[:tool_error, "provider has no working hours on #{parsed_date.iso8601}"] if working_hours.none?

        slots = WorkingHourSchedule::AvailableSlots.new(owner: provider, date: parsed_date).call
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
    end
  end
end
```

(The private `open_slots_for` method is removed — its logic now lives in the shared service. Everything else, including both `Failure` messages and the `slots.first(10)` cap, is unchanged.)

- [ ] **Step 6: Update the legacy Assistant tool the same way**

In `app/domains/assistant/services/booking_agent/tools/list_available_slots.rb`, change:

```ruby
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

to:

```ruby
        def execute(provider_code:, date:)
          provider = Provider::Profile.find_by(code: provider_code)
          return {error: "provider_not_found"} unless provider

          parsed_date = parse_date(date)
          return {error: "invalid_date"} unless parsed_date

          working_hours = provider.working_hours.where(wday: parsed_date.wday)
          return {error: "no_working_hours", date: parsed_date.iso8601} if working_hours.none?

          slots = WorkingHourSchedule::AvailableSlots.new(owner: provider, date: parsed_date).call
          return {error: "no_slots_available", date: parsed_date.iso8601} if slots.empty?

          {provider_code: provider.code, date: parsed_date.iso8601, slots: slots.first(10)}
        end

        private

        def parse_date(value)
          Date.parse(value)
        rescue ArgumentError, TypeError
          nil
        end
      end
    end
  end
end
```

- [ ] **Step 7: Re-run both existing tool specs to confirm no regression**

These tools' behavior and error messages are unchanged, so their existing specs need no edits — just confirm they still pass:

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/list_available_slots_spec.rb spec/domains/assistant/booking_agent/tools/list_available_slots_spec.rb`
Expected: PASS — all examples green (6 + 6 examples), no changes needed to either spec file.

- [ ] **Step 8: Rubocop**

Run: `with-rvm bundle exec rubocop app/models/concerns/working_hour_schedule/available_slots.rb spec/models/concerns/working_hour_schedule/available_slots_spec.rb app/domains/re_act/agents/tools/list_available_slots.rb app/domains/assistant/services/booking_agent/tools/list_available_slots.rb`
Expected: `no offenses detected`.

- [ ] **Step 9: Commit**

```bash
git add app/models/concerns/working_hour_schedule/available_slots.rb \
  spec/models/concerns/working_hour_schedule/available_slots_spec.rb \
  app/domains/re_act/agents/tools/list_available_slots.rb \
  app/domains/assistant/services/booking_agent/tools/list_available_slots.rb
git commit -m "$(cat <<'EOF'
✨ Extract WorkingHourSchedule::AvailableSlots from duplicated tool logic

The ReAct and legacy Assistant list_available_slots tools each computed
open hourly slots identically. Extracted into one shared service so the
upcoming provider-facing JSON endpoint doesn't add a third copy; both
tools' behavior and error messages are unchanged.
EOF
)"
```

---

### Task 3: `GET /api/providers/:provider_id/available_slots`

**Files:**
- Create: `app/controllers/api/providers/available_slots_controller.rb`
- Modify: `config/routes/api.rb`
- Create: `spec/requests/api/providers/available_slots_spec.rb`

**Interfaces:**
- Consumes: `WorkingHourSchedule::AvailableSlots` (Task 2), `API::BaseController` (existing — Devise session auth + tenant switch via `before_action`s), `Provider::Profile.find_by!(code:)` (existing pattern).
- Produces: `GET /api/providers/:provider_id/available_slots?date=YYYY-MM-DD` → `200 {"provider_code": "...", "date": "...", "slots": ["...", ...]}` | `404 {"error": "provider_not_found"}` | `422 {"error": "invalid_date"}` | `401 {"error": "unauthorized"}`.

- [ ] **Step 1: Write the failing request spec**

Create `spec/requests/api/providers/available_slots_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Providers::AvailableSlotsController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "GET /api/providers/:provider_id/available_slots" do
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 12, slots: 1) }

    it "returns every open hourly slot for the date" do
      get "/api/providers/#{alice.code}/available_slots", params: {date: monday.iso8601}

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["provider_code"]).to eq(alice.code)
      expect(body["date"]).to eq(monday.iso8601)
      expect(body["slots"]).to eq([9, 10, 11].map { |h| monday.in_time_zone.change(hour: h).iso8601 })
    end

    it "excludes a slot already at capacity" do
      Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: 10))

      get "/api/providers/#{alice.code}/available_slots", params: {date: monday.iso8601}

      expect(response.parsed_body["slots"]).not_to include(monday.in_time_zone.change(hour: 10).iso8601)
    end

    it "returns an empty slots array when the provider has no working hours that weekday" do
      tuesday = monday + 1.day

      get "/api/providers/#{alice.code}/available_slots", params: {date: tuesday.iso8601}

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["slots"]).to eq([])
    end

    it "returns 404 for an unknown provider code" do
      get "/api/providers/UNKNOWN/available_slots", params: {date: monday.iso8601}

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("provider_not_found")
    end

    it "returns 422 for an unparseable date" do
      get "/api/providers/#{alice.code}/available_slots", params: {date: "not a date"}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("invalid_date")
    end

    it "returns 401 when not signed in" do
      sign_out account

      get "/api/providers/#{alice.code}/available_slots", params: {date: monday.iso8601}

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/requests/api/providers/available_slots_spec.rb`
Expected: FAIL — `A route matching "/api/providers/.../available_slots" could not be found` (route doesn't exist yet).

- [ ] **Step 3: Add the route**

In `config/routes/api.rb`, change:

```ruby
  resources :providers, only: [:index, :show, :create, :update, :destroy] do
    member { get :earnings, to: "providers/earnings#show" }
    resources :working_hours,
      only: [:index, :create, :update, :destroy],
      module: :providers
    resources :payouts, only: [:index, :create, :show], module: :providers
  end
```

to:

```ruby
  resources :providers, only: [:index, :show, :create, :update, :destroy] do
    member { get :earnings, to: "providers/earnings#show" }
    resources :working_hours,
      only: [:index, :create, :update, :destroy],
      module: :providers
    resources :available_slots, only: [:index], module: :providers
    resources :payouts, only: [:index, :create, :show], module: :providers
  end
```

- [ ] **Step 4: Write the controller**

Create `app/controllers/api/providers/available_slots_controller.rb`:

```ruby
# frozen_string_literal: true

module API
  module Providers
    class AvailableSlotsController < API::BaseController
      before_action :set_provider

      def index
        date = parse_date(params[:date])
        return render_error(:invalid_date, :unprocessable_entity) unless date

        slots = WorkingHourSchedule::AvailableSlots.new(owner: @provider, date: date).call
        render json: {provider_code: @provider.code, date: date.iso8601, slots: slots}
      end

      private

      def set_provider
        @provider = Provider::Profile.find_by!(code: params[:provider_id])
      rescue ActiveRecord::RecordNotFound
        render_error(:provider_not_found, :not_found)
      end

      def parse_date(value)
        Date.parse(value)
      rescue ArgumentError, TypeError
        nil
      end
    end
  end
end
```

- [ ] **Step 5: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/requests/api/providers/available_slots_spec.rb`
Expected: PASS — 6 examples, 0 failures.

- [ ] **Step 6: Rubocop**

Run: `with-rvm bundle exec rubocop app/controllers/api/providers/available_slots_controller.rb config/routes/api.rb spec/requests/api/providers/available_slots_spec.rb`
Expected: `no offenses detected`.

- [ ] **Step 7: Commit**

```bash
git add app/controllers/api/providers/available_slots_controller.rb \
  config/routes/api.rb \
  spec/requests/api/providers/available_slots_spec.rb
git commit -m "$(cat <<'EOF'
✨ Add GET /api/providers/:id/available_slots endpoint

Exposes WorkingHourSchedule::AvailableSlots over authenticated JSON so the
upcoming chat date/time picker can query live provider availability
directly, without going through the chat/LLM path.
EOF
)"
```

---

### Task 4: Frontend derived lists + all 4 templates

**Files:**
- Modify: `app/frontend/features/Chat/Box/useCommandTemplates.js`
- Modify: `app/frontend/features/Chat/Box/__tests__/useCommandTemplates.test.js`

**Interfaces:**
- Produces: `useCommandTemplates().commandTemplates` now also includes 4 new template families (`book `, `cancel booking `, `reschedule booking `, `check in booking `). New named export `DATE_TIME_TEMPLATES` — an array describing the 2 templates that have a date/time slot, consumed by Task 6:
  ```js
  export const DATE_TIME_TEMPLATES = [
    { slotName: "date & time", prefixPattern: /^book .+ with .+ for /, providerCodePattern: /#(P[A-Za-z0-9]+)/, providerSource: "text" },
    { slotName: "new date & time", prefixPattern: /^reschedule booking .+ to /, providerCodePattern: /#(Q[A-Za-z0-9]+)/, providerSource: "booking" },
  ];
  ```
  (`providerCodePattern` is deliberately unanchored to the trailing literal —
  `tentative_bookings` options embed a `(schedule)` parenthetical between the
  code and the following literal, e.g. `"...#Q1 (Jul 15, 2026 10:00 AM -
  11:00 AM) to "`, so an end-anchored pattern like `/#(Q[A-Za-z0-9]+) to $/`
  would never match. Each template has exactly one slot of the relevant
  prefix (`P` for book_appointment's provider, `Q` for reschedule_booking's
  booking), so a plain unanchored first-match is unambiguous.)
- Consumes: `filterCustomersByBookings` (existing, `app/frontend/features/Chat/CareAppContext.jsx`), `useCareApp()` (existing).

- [ ] **Step 1: Write the failing tests**

In `app/frontend/features/Chat/Box/__tests__/useCommandTemplates.test.js`, add these `describe` blocks right before the final closing `});` of the file (after the `"standalone queue customer template..."` block, so after line 1485's closing `});`, before the outer `});` on line 1486):

```javascript
  describe("book_appointment template", () => {
    it("appears when there are customers and available providers", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ");
      expect(template).toBeDefined();
    });

    it("has the correct structure: book, customer, with, provider, for, date & time", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ");
      expect(template.segments).toHaveLength(6);
      expect(template.segments[0]).toMatchObject({ type: "literal", text: "book " });
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "customer" });
      expect(template.segments[2]).toMatchObject({ type: "literal", text: " with " });
      expect(template.segments[3]).toMatchObject({ type: "slot", name: "provider" });
      expect(template.segments[4]).toMatchObject({ type: "literal", text: " for " });
      expect(template.segments[5]).toMatchObject({ type: "slot", name: "date & time", freeform: true, options: [] });
    });

    it("customer slot includes any customer regardless of booking status", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ");
      const customerSlot = template.segments.find((s) => s.name === "customer");
      expect(customerSlot.options).toEqual(["Carl Booking #C-001"]);
    });

    it("provider slot includes all providers regardless of availability", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER, UNAVAILABLE_PROVIDER]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ");
      const providerSlot = template.segments.find((s) => s.name === "provider");
      expect(providerSlot.options).toEqual(["Dr. Smith #P-001", "Dr. Jones #P-002"]);
    });

    it("is absent when there are no customers", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ")).toBeUndefined();
    });

    it("is absent when there are no providers", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
      });

      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ")).toBeUndefined();
    });

    it("is available without a checked-in cashier", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      // no simulateCheckedInCashier
      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ")).toBeDefined();
    });
  });

  describe("cancel_booking / reschedule_booking / check_in_booking templates", () => {
    const TENTATIVE = makeCustomerWithBookings("Carl Booking", "Tentative", {
      queue_id: "Q-001",
      schedule: "Jul 15, 2026 10:00 AM - 11:00 AM",
    });

    it("cancel booking template appears for a tentative booking and has the right structure", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([TENTATIVE]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "cancel booking ");
      expect(template).toBeDefined();
      expect(template.segments).toHaveLength(2);
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "booking" });
      expect(template.segments[1].options).toEqual(["Carl Booking #Q-001 (Jul 15, 2026 10:00 AM - 11:00 AM)"]);
    });

    it("reschedule booking template has the right structure", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([TENTATIVE]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "reschedule booking ");
      expect(template).toBeDefined();
      expect(template.segments).toHaveLength(4);
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "booking" });
      expect(template.segments[2]).toMatchObject({ type: "literal", text: " to " });
      expect(template.segments[3]).toMatchObject({ type: "slot", name: "new date & time", freeform: true, options: [] });
    });

    it("check in booking template has the right structure", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([TENTATIVE]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "check in booking ");
      expect(template).toBeDefined();
      expect(template.segments).toHaveLength(2);
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "booking" });
    });

    it("all three are absent when there are no tentative bookings", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([makeCustomerWithBookings("Alice", "Upcoming")]));
      });

      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "cancel booking ")).toBeUndefined();
      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "reschedule booking ")).toBeUndefined();
      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "check in booking ")).toBeUndefined();
    });

    it("booking slot excludes non-tentative bookings for the same customer", () => {
      const multi = {
        id: "Carl",
        name: "Carl Booking",
        bookings: [
          { queue_status: "Tentative", queue_id: "Q-001", schedule: "Jul 15, 2026 10:00 AM - 11:00 AM" },
          { queue_status: "Cancelled", queue_id: "Q-002", schedule: "Jul 10, 2026 9:00 AM - 10:00 AM" },
        ],
      };
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([multi]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "cancel booking ");
      const bookingSlot = template.segments.find((s) => s.name === "booking");
      expect(bookingSlot.options).toEqual(["Carl Booking #Q-001 (Jul 15, 2026 10:00 AM - 11:00 AM)"]);
    });
  });

  describe("DATE_TIME_TEMPLATES export", () => {
    it("describes the book_appointment and reschedule_booking date/time slots", () => {
      const { DATE_TIME_TEMPLATES } = require("../useCommandTemplates");
      expect(DATE_TIME_TEMPLATES).toHaveLength(2);
      expect("book with alice for ".match(DATE_TIME_TEMPLATES[0].prefixPattern)).toBeNull();
      expect("book Carl #C1 with Alice #P1 for ".match(DATE_TIME_TEMPLATES[0].prefixPattern)[0]).toBe(
        "book Carl #C1 with Alice #P1 for ",
      );
      expect("reschedule booking Carl #Q1 to ".match(DATE_TIME_TEMPLATES[1].prefixPattern)[0]).toBe(
        "reschedule booking Carl #Q1 to ",
      );
    });
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `npm test -- useCommandTemplates` (or `rtk npm test -- useCommandTemplates` per this repo's RTK wrapper)
Expected: FAIL — the new templates don't exist yet (`template` is `undefined` in every new assertion), and `DATE_TIME_TEMPLATES` is undefined.

- [ ] **Step 3: Add the derived lists and template builder functions**

In `app/frontend/features/Chat/Box/useCommandTemplates.js`, add these constants right after the imports (after line 9, before `function unAssignedWaitingCustomersCommandTemplates`):

```javascript
// providerCodePattern is unanchored to the trailing literal — tentative_bookings
// options embed a "(schedule)" parenthetical between the code and the
// following literal (e.g. "...#Q1 (Jul 15, 2026 10:00 AM - 11:00 AM) to "),
// so an end-anchored pattern would never match. Each template has exactly
// one slot of the relevant prefix, so an unanchored first-match is safe.
export const DATE_TIME_TEMPLATES = [
  {
    slotName: "date & time",
    prefixPattern: /^book .+ with .+ for /,
    providerCodePattern: /#(P[A-Za-z0-9]+)/,
    providerSource: "text",
  },
  {
    slotName: "new date & time",
    prefixPattern: /^reschedule booking .+ to /,
    providerCodePattern: /#(Q[A-Za-z0-9]+)/,
    providerSource: "booking",
  },
];
```

Then, in the "// NOTE: below are command templates that we don't require checkedin cashier" section, add these 4 new functions right after `customerUtilsTemplates` (after its closing `}` around line 302, before `export function useCommandTemplates()`):

```javascript
function bookAppointmentTemplate({ customers, providers }) {
  if (customers.length == 0 || providers.length == 0) return [];

  return [
    {
      segments: [
        { type: "literal", text: "book " },
        { type: "slot", name: "customer", options: customers },
        { type: "literal", text: " with " },
        { type: "slot", name: "provider", options: providers },
        { type: "literal", text: " for " },
        { type: "slot", name: "date & time", options: [], freeform: true },
      ],
    },
  ];
}

function cancelBookingTemplate({ tentative_bookings }) {
  if (tentative_bookings.length == 0) return [];

  return [
    {
      segments: [
        { type: "literal", text: "cancel booking " },
        { type: "slot", name: "booking", options: tentative_bookings },
      ],
    },
  ];
}

function rescheduleBookingTemplate({ tentative_bookings }) {
  if (tentative_bookings.length == 0) return [];

  return [
    {
      segments: [
        { type: "literal", text: "reschedule booking " },
        { type: "slot", name: "booking", options: tentative_bookings },
        { type: "literal", text: " to " },
        { type: "slot", name: "new date & time", options: [], freeform: true },
      ],
    },
  ];
}

function checkInBookingTemplate({ tentative_bookings }) {
  if (tentative_bookings.length == 0) return [];

  return [
    {
      segments: [
        { type: "literal", text: "check in booking " },
        { type: "slot", name: "booking", options: tentative_bookings },
      ],
    },
  ];
}
```

- [ ] **Step 4: Wire the derived lists and templates into `useCommandTemplates()`**

In the same file, change:

```javascript
  const all_providers = providers.map((pro) => [pro.name, pro.id].join(" #")).toJS()

  const checkedInCashier = account && cashier;
```

to:

```javascript
  const all_providers = providers.map((pro) => [pro.name, pro.id].join(" #")).toJS()

  const all_customers = customers.map((c) => [c.name, c.id].join(" #")).toJS();

  const tentative_bookings = filterCustomersByBookings(
    customers,
    "Tentative",
    (booking, customer) => [customer.name, booking.queue_id].join(" #") + ` (${booking.schedule})`,
  ).toJS();

  const checkedInCashier = account && cashier;
```

Then change:

```javascript
  const commandTemplates = useMemo(
    () => [
      ...cancelQueuedCustomerTemplate({
        waiting_customers: waiting_customers
      }),

      ...transferQueuedCustomerTemplate({
        waiting_customers: waiting_customers,
        available_providers
      }),

      ...enqueueCustomerTemplates({ providers: all_providers }),

      ...markProviderAttendance({ providers: all_providers }),

      ...customerUtilsTemplates(),
    ],
    [account, cashier, services, customers, providers, orders],
  );
```

to:

```javascript
  const commandTemplates = useMemo(
    () => [
      ...cancelQueuedCustomerTemplate({
        waiting_customers: waiting_customers
      }),

      ...transferQueuedCustomerTemplate({
        waiting_customers: waiting_customers,
        available_providers
      }),

      ...enqueueCustomerTemplates({ providers: all_providers }),

      ...markProviderAttendance({ providers: all_providers }),

      ...customerUtilsTemplates(),

      ...bookAppointmentTemplate({ customers: all_customers, providers: all_providers }),

      ...cancelBookingTemplate({ tentative_bookings }),

      ...rescheduleBookingTemplate({ tentative_bookings }),

      ...checkInBookingTemplate({ tentative_bookings }),
    ],
    [account, cashier, services, customers, providers, orders],
  );
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `npm test -- useCommandTemplates`
Expected: PASS — all examples green, including every pre-existing test (the new templates are additive; nothing existing changes position or shape).

- [ ] **Step 6: Lint**

Run: `npm run lint`
Expected: no errors (this script lints the whole `app/frontend` tree — there's no per-file mode).

- [ ] **Step 7: Commit**

```bash
git add app/frontend/features/Chat/Box/useCommandTemplates.js \
  app/frontend/features/Chat/Box/__tests__/useCommandTemplates.test.js
git commit -m "$(cat <<'EOF'
✨ Add book/cancel/reschedule/check-in command templates

All 4 BookingAgent write tools now have quick-command templates in the
always-available tier. Also exports DATE_TIME_TEMPLATES, describing the
book/reschedule date & time slots for the upcoming chip+picker component.
EOF
)"
```

---

### Task 5: `useAvailableSlots` hook

**Files:**
- Create: `app/frontend/features/Chat/Box/useAvailableSlots.js`
- Create: `app/frontend/features/Chat/Box/__tests__/useAvailableSlots.test.js`

**Interfaces:**
- Consumes: `apiFetch` (existing, `app/frontend/lib/apiFetch.ts`), `useQuery` (`@tanstack/react-query`), the endpoint from Task 3.
- Produces: `useAvailableSlots(providerCode, dateISO) -> { data: {provider_code, date, slots} | undefined, isLoading, ... }` (a `useQuery` result) — `enabled: false` (no fetch) when either argument is falsy.

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Chat/Box/__tests__/useAvailableSlots.test.js`:

```javascript
import { renderHook } from "@testing-library/react";
import { useAvailableSlots } from "../useAvailableSlots";

jest.mock("@tanstack/react-query", () => ({
  ...jest.requireActual("@tanstack/react-query"),
  useQuery: jest.fn(),
}));

jest.mock("@/lib/apiFetch", () => ({ apiFetch: jest.fn().mockResolvedValue({ slots: [] }) }));

const { useQuery } = require("@tanstack/react-query");
const { apiFetch } = require("@/lib/apiFetch");

describe("useAvailableSlots", () => {
  let capturedArgs;

  beforeEach(() => {
    jest.clearAllMocks();
    useQuery.mockImplementation((args) => {
      capturedArgs = args;
      return { data: undefined, isLoading: true };
    });
  });

  it("fetches the provider's available slots for the given date", async () => {
    renderHook(() => useAvailableSlots("PABC1", "2026-07-15"));
    await capturedArgs.queryFn();

    expect(apiFetch).toHaveBeenCalledWith("/api/providers/PABC1/available_slots?date=2026-07-15");
  });

  it("keys the query on provider code and date", () => {
    renderHook(() => useAvailableSlots("PABC1", "2026-07-15"));
    expect(capturedArgs.queryKey).toEqual(["provider", "PABC1", "available-slots", "2026-07-15"]);
  });

  it("is disabled when providerCode is missing", () => {
    renderHook(() => useAvailableSlots(null, "2026-07-15"));
    expect(capturedArgs.enabled).toBe(false);
  });

  it("is disabled when date is missing", () => {
    renderHook(() => useAvailableSlots("PABC1", null));
    expect(capturedArgs.enabled).toBe(false);
  });

  it("is enabled when both providerCode and date are present", () => {
    renderHook(() => useAvailableSlots("PABC1", "2026-07-15"));
    expect(capturedArgs.enabled).toBe(true);
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `npm test -- useAvailableSlots`
Expected: FAIL — `Cannot find module '../useAvailableSlots'`.

- [ ] **Step 3: Write the hook**

Create `app/frontend/features/Chat/Box/useAvailableSlots.js`:

```javascript
import { useQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export function useAvailableSlots(providerCode, date) {
  return useQuery({
    queryKey: ["provider", providerCode, "available-slots", date],
    queryFn: () => apiFetch(`/api/providers/${providerCode}/available_slots?date=${date}`),
    enabled: Boolean(providerCode && date),
  });
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `npm test -- useAvailableSlots`
Expected: PASS — 5 examples, 0 failures.

- [ ] **Step 5: Lint**

Run: `npm run lint`
Expected: no errors.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/Box/useAvailableSlots.js \
  app/frontend/features/Chat/Box/__tests__/useAvailableSlots.test.js
git commit -m "$(cat <<'EOF'
✨ Add useAvailableSlots hook for the date/time picker

Thin react-query wrapper around GET /api/providers/:id/available_slots,
matching the existing useWorkingHours.ts convention.
EOF
)"
```

---

### Task 6: `DateTimeChipOverlay` + `DateTimePickerPlugin`

**Files:**
- Create: `app/frontend/features/Chat/Box/DateTimeChipOverlay.jsx`
- Create: `app/frontend/features/Chat/Box/DateTimePickerPlugin.jsx`
- Create: `app/frontend/features/Chat/Box/__tests__/DateTimeChipOverlay.test.jsx`
- Create: `app/frontend/features/Chat/Box/__tests__/DateTimePickerPlugin.test.jsx`

**Interfaces:**
- Consumes: `DATE_TIME_TEMPLATES` (Task 4), `useAvailableSlots` (Task 5), `selectSuggestion` (existing, `suggestionUtils.js`), `useCareApp`/`filterCustomersByBookings` (existing), Catalyst `Popover`/`PopoverButton`/`PopoverPanel` (existing, `app/frontend/components/catalyst/popover.jsx`).
- Produces: `findActiveDateTimeSlot(lastLine) -> { config, prefixLength, tail } | null` (exported from `DateTimeChipOverlay.jsx` — pure function, no active date/time-having template prefix matched → `null`). `<DateTimeChipOverlay active isChip pendingDelete />` — presentational, renders the spacer + ghost-hotspot or chip as a `PopoverButton` (must be rendered inside a `<Popover>` — done by `DateTimePickerPlugin`). `<DateTimePickerPlugin />` — the stateful sibling registered in `Pill` (Task 7); no props.

- [ ] **Step 1: Write the failing test for `findActiveDateTimeSlot` and the presentational overlay**

Create `app/frontend/features/Chat/Box/__tests__/DateTimeChipOverlay.test.jsx`:

```javascript
import { render, screen } from "@testing-library/react";
import { findActiveDateTimeSlot, DateTimeChipOverlay } from "../DateTimeChipOverlay";

describe("findActiveDateTimeSlot", () => {
  it("returns null when the line matches no date/time template", () => {
    expect(findActiveDateTimeSlot("queue customer Carl for Alice #P1")).toBeNull();
  });

  it("matches the book_appointment prefix and captures the tail", () => {
    const active = findActiveDateTimeSlot("book Carl #C1 with Alice #P1 for 2026-07-15T14:00:00");
    expect(active).not.toBeNull();
    expect(active.tail).toBe("2026-07-15T14:00:00");
    expect(active.config.slotName).toBe("date & time");
  });

  it("matches the reschedule_booking prefix and captures the tail", () => {
    const active = findActiveDateTimeSlot("reschedule booking Carl #Q1 (Jul 15) to 2026-07-16T09:00:00");
    expect(active).not.toBeNull();
    expect(active.tail).toBe("2026-07-16T09:00:00");
    expect(active.config.slotName).toBe("new date & time");
  });

  it("captures an empty tail when nothing has been typed yet", () => {
    const active = findActiveDateTimeSlot("book Carl #C1 with Alice #P1 for ");
    expect(active.tail).toBe("");
  });
});

describe("DateTimeChipOverlay", () => {
  const PREFIX = "book Carl #C1 with Alice #P1 for ";
  const bookActive = findActiveDateTimeSlot(`${PREFIX}2026-07-15T14:00:00`);

  it("renders nothing when there is no active slot", () => {
    const { container } = render(
      <DateTimeChipOverlay active={null} isChip={false} pendingDelete={false} spacerText="" />,
    );
    expect(container).toBeEmptyDOMElement();
  });

  it("renders the spacer text matching everything before the tail", () => {
    render(<DateTimeChipOverlay active={bookActive} isChip pendingDelete={false} spacerText={PREFIX} />);
    expect(screen.getByText(PREFIX, { exact: true })).toBeInTheDocument();
  });

  it("renders a formatted chip label when isChip is true", () => {
    render(<DateTimeChipOverlay active={bookActive} isChip pendingDelete={false} spacerText={PREFIX} />);
    expect(screen.getByRole("button")).toHaveTextContent("Jul 15");
  });

  it("shows a red pending-delete treatment when pendingDelete is true", () => {
    render(<DateTimeChipOverlay active={bookActive} isChip pendingDelete spacerText={PREFIX} />);
    expect(screen.getByRole("button").className).toMatch(/red/);
  });

  it("renders an unlabeled hotspot (no chip styling) when isChip is false", () => {
    const emptyActive = findActiveDateTimeSlot(PREFIX);
    render(<DateTimeChipOverlay active={emptyActive} isChip={false} pendingDelete={false} spacerText={PREFIX} />);
    expect(screen.getByRole("button")).toHaveTextContent("");
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `npm test -- DateTimeChipOverlay`
Expected: FAIL — `Cannot find module '../DateTimeChipOverlay'`.

- [ ] **Step 3: Write `DateTimeChipOverlay.jsx`**

Create `app/frontend/features/Chat/Box/DateTimeChipOverlay.jsx`:

```jsx
import clsx from "clsx";
import dayjs from "dayjs";
import { PopoverButton } from "@/components/catalyst/popover";
import { DATE_TIME_TEMPLATES } from "./useCommandTemplates";

// Finds the active date/time slot (if any) in the current line: which
// book_appointment/reschedule_booking template's literal prefix matches,
// and what trailing text (if any) follows it. Deliberately regex-based
// against each template's known literal wording (see DATE_TIME_TEMPLATES in
// useCommandTemplates.js) rather than re-deriving the general slot-matching
// engine in useTemplateMatches.js — these two templates always place the
// date/time slot last, so a simple prefix match is sufficient and this
// stays a plain, independently-testable function.
export function findActiveDateTimeSlot(lastLine) {
  for (const config of DATE_TIME_TEMPLATES) {
    const match = lastLine.match(config.prefixPattern);
    if (!match) continue;

    return { config, prefixLength: match[0].length, tail: lastLine.slice(match[0].length) };
  }
  return null;
}

// Presentational only: given the detected active slot and whether it's
// filled (isChip), renders the invisible layout-matching spacer (same
// technique AutocompletePlugin uses for ghost text) followed by either a
// styled chip or an unlabeled clickable hotspot. Must render inside a
// <Popover> (see DateTimePickerPlugin) so PopoverButton's click opens the
// picker automatically — this component owns no open/close state itself.
export function DateTimeChipOverlay({ active, isChip, pendingDelete, spacerText }) {
  if (!active) return null;

  return (
    <div className="pointer-events-none absolute top-0 left-0 right-0">
      <span className="invisible whitespace-pre">{spacerText}</span>
      <PopoverButton
        as="span"
        aria-label="Pick a date and time"
        className={clsx(
          "pointer-events-auto inline-block cursor-pointer align-baseline",
          isChip
            ? clsx(
                "rounded-md border px-1.5 py-0 text-xs",
                pendingDelete
                  ? "border-red-400 bg-red-100 dark:bg-red-950"
                  : "border-blue-400 bg-blue-100 dark:bg-blue-950",
              )
            : "h-4 min-w-16",
        )}
      >
        {isChip ? `📅 ${dayjs(active.tail).format("MMM D, h:mm A")}` : ""}
      </PopoverButton>
    </div>
  );
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `npm test -- DateTimeChipOverlay`
Expected: PASS — 9 examples, 0 failures. (Note: Step 1's tests render `<DateTimeChipOverlay>` standalone, outside a `<Popover>` — Headless UI's `PopoverButton` renders fine without a surrounding `Popover` in a plain render/click sense for these assertions since none of them click it; if `PopoverButton` errors when unwrapped, wrap the 3 chip-rendering tests' `render(...)` calls in `<Popover>{...}</Popover>` imported from `@/components/catalyst/popover` — resolve this during the RED/GREEN loop, whichever the real Headless UI behavior requires.)

- [ ] **Step 5: Write the failing test for `DateTimePickerPlugin`**

Create `app/frontend/features/Chat/Box/__tests__/DateTimePickerPlugin.test.jsx`:

```javascript
import { act, render, screen, fireEvent, waitFor } from "@testing-library/react";
import { List } from "immutable";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { DateTimePickerPlugin } from "../DateTimePickerPlugin";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { useAvailableSlots } from "../useAvailableSlots";

jest.mock("@/features/Chat/CareAppContext", () => ({
  useCareApp: jest.fn(),
  filterCustomersByBookings: jest.requireActual("@/features/Chat/CareAppContext").filterCustomersByBookings,
}));
jest.mock("../useAvailableSlots", () => ({ useAvailableSlots: jest.fn() }));
jest.mock("../suggestionUtils", () => ({ selectSuggestion: jest.fn() }));

const { selectSuggestion } = require("../suggestionUtils");

function seedText(text) {
  const { $getRoot } = require("lexical");
  $getRoot.mockReturnValue({ getTextContent: jest.fn(() => text), clear: jest.fn(), append: jest.fn() });
}

function flushUpdateListeners() {
  mockEditor.updateListeners.forEach((l) => {
    act(() => l({ editorState: { read: (fn) => fn() } }));
  });
}

function pressBackspace() {
  const handler = mockEditor.registeredCommands.get("KEY_BACKSPACE_COMMAND");
  let result;
  act(() => {
    result = handler?.({ preventDefault: jest.fn() });
  });
  return result;
}

describe("DateTimePickerPlugin", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    useCareApp.mockReturnValue({ customers: new List([]) });
    useAvailableSlots.mockReturnValue({ data: { slots: [] }, isLoading: false });
    seedText("");
  });

  it("renders nothing when no date/time slot is active", () => {
    seedText("show customers");
    const { container } = render(<DateTimePickerPlugin />);
    flushUpdateListeners();
    expect(container.querySelector('[aria-label="Pick a date and time"]')).toBeNull();
  });

  it("renders the ghost hotspot when the book_appointment date & time slot is empty", () => {
    seedText("book Carl #C1 with Alice #P1 for ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();
    expect(screen.getByLabelText("Pick a date and time")).toBeInTheDocument();
  });

  it("renders a chip when the date & time slot is already filled", () => {
    seedText("book Carl #C1 with Alice #P1 for 2026-07-15T14:00:00");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();
    expect(screen.getByText(/Jul 15/)).toBeInTheDocument();
  });

  it("resolves the provider code from #P text for book_appointment", async () => {
    seedText("book Carl #C1 with Alice #P1 for ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    fireEvent.click(screen.getByLabelText("Pick a date and time"));

    await waitFor(() => expect(useAvailableSlots).toHaveBeenCalledWith("P1", expect.any(String)));
  });

  it("resolves the provider code via tentativeBookingProviderCodes for reschedule_booking", async () => {
    useCareApp.mockReturnValue({
      customers: new List([
        { id: "C1", name: "Carl", bookings: [{ queue_status: "Tentative", queue_id: "Q1", pro_code: "P9" }] },
      ]),
    });
    seedText("reschedule booking Carl #Q1 (Jul 15) to ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    fireEvent.click(screen.getByLabelText("Pick a date and time"));

    await waitFor(() => expect(useAvailableSlots).toHaveBeenCalledWith("P9", expect.any(String)));
  });

  it("writes the confirmed slot back as plain text via selectSuggestion", async () => {
    // A slot 2 days out at a fixed hour — computed relative to "now" (not a
    // hardcoded date) so this test doesn't rot once the real date passes it;
    // the panel filters returned slots to ones after "now".
    const dayjs = require("dayjs");
    const futureSlotISO = dayjs().add(2, "day").hour(14).minute(0).second(0).format("YYYY-MM-DDTHH:mm:ss");
    useAvailableSlots.mockReturnValue({
      data: { slots: [futureSlotISO] },
      isLoading: false,
    });
    seedText("book Carl #C1 with Alice #P1 for ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    fireEvent.click(screen.getByLabelText("Pick a date and time"));
    fireEvent.click(await screen.findByText("2:00 PM"));

    expect(selectSuggestion).toHaveBeenCalledWith(
      mockEditor,
      `book Carl #C1 with Alice #P1 for ${futureSlotISO}`,
    );
  });

  it("select-then-delete: first backspace sets pending-delete without changing text", () => {
    seedText("book Carl #C1 with Alice #P1 for 2026-07-15T14:00:00");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    const result = pressBackspace();

    expect(result).toBe(true);
    expect(selectSuggestion).not.toHaveBeenCalled();
    expect(screen.getByText(/Jul 15/).className).toMatch(/red/);
  });

  it("select-then-delete: second backspace removes the chip via selectSuggestion", () => {
    seedText("book Carl #C1 with Alice #P1 for 2026-07-15T14:00:00");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    pressBackspace();
    pressBackspace();

    expect(selectSuggestion).toHaveBeenCalledWith(mockEditor, "book Carl #C1 with Alice #P1 for ");
  });

  it("does not register a backspace handler when the slot isn't a filled chip", () => {
    seedText("book Carl #C1 with Alice #P1 for ");
    render(<DateTimePickerPlugin />);
    flushUpdateListeners();

    const result = pressBackspace();

    expect(result).toBeUndefined();
  });
});
```

- [ ] **Step 6: Run the test to verify it fails**

Run: `npm test -- DateTimePickerPlugin`
Expected: FAIL — `Cannot find module '../DateTimePickerPlugin'`.

- [ ] **Step 7: Write `DateTimePickerPlugin.jsx`**

Create `app/frontend/features/Chat/Box/DateTimePickerPlugin.jsx`:

```jsx
import { useEffect, useMemo, useState } from "react";
import clsx from "clsx";
import dayjs from "dayjs";
import { $getRoot, KEY_BACKSPACE_COMMAND, COMMAND_PRIORITY_HIGH } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { Popover, PopoverPanel } from "@/components/catalyst/popover";
import { useCareApp, filterCustomersByBookings } from "@/features/Chat/CareAppContext";
import { findActiveDateTimeSlot, DateTimeChipOverlay } from "./DateTimeChipOverlay";
import { useAvailableSlots } from "./useAvailableSlots";
import { selectSuggestion } from "./suggestionUtils";

const ISO_DATE_TIME_PATTERN = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$/;

function resolveProviderCode(config, prefixText, tentativeBookingProviderCodes) {
  const match = prefixText.match(config.providerCodePattern);
  if (!match) return null;

  return config.providerSource === "text" ? match[1] : (tentativeBookingProviderCodes[match[1]] ?? null);
}

function DateTimePickerPanel({ providerCode, initialDate, onConfirm }) {
  const [view, setView] = useState("time");
  const [selectedDate, setSelectedDate] = useState(initialDate);
  const [calendarMonth, setCalendarMonth] = useState(initialDate.startOf("month"));
  const now = dayjs();

  const { data, isLoading } = useAvailableSlots(providerCode, selectedDate.format("YYYY-MM-DD"));
  const slots = (data?.slots ?? []).filter((iso) => dayjs(iso).isAfter(now));

  if (view === "calendar") {
    const startOfMonth = calendarMonth.startOf("month");
    const startWeekday = startOfMonth.day();
    const daysInMonth = calendarMonth.daysInMonth();
    const isPrevDisabled = calendarMonth.endOf("month").isBefore(now, "day");

    return (
      <div className="w-80 p-2 text-sm">
        <div className="mb-2 flex items-center justify-between">
          <span className="font-semibold">Pick a date</span>
          <button type="button" className="text-xs underline" onClick={() => setView("time")}>
            zoom in to today&apos;s times
          </button>
        </div>
        <div className="mb-2 flex items-center justify-between text-xs">
          <button
            type="button"
            disabled={isPrevDisabled}
            className="disabled:opacity-25"
            onClick={() => setCalendarMonth((m) => m.subtract(1, "month"))}
          >
            ‹ {calendarMonth.subtract(1, "month").format("MMM")}
          </button>
          <span className="font-medium">{calendarMonth.format("MMMM YYYY")}</span>
          <button type="button" onClick={() => setCalendarMonth((m) => m.add(1, "month"))}>
            {calendarMonth.add(1, "month").format("MMM")} ›
          </button>
        </div>
        <div className="grid grid-cols-7 gap-0.5 text-center">
          {["S", "M", "T", "W", "T", "F", "S"].map((d, i) => (
            <div key={i} className="text-[10px] opacity-50">{d}</div>
          ))}
          {Array.from({ length: startWeekday }).map((_, i) => (
            <div key={`pad-${i}`} />
          ))}
          {Array.from({ length: daysInMonth }).map((_, i) => {
            const day = startOfMonth.add(i, "day");
            const isPast = day.isBefore(now, "day");
            return (
              <button
                type="button"
                key={day.format("YYYY-MM-DD")}
                disabled={isPast}
                className={clsx(
                  "rounded py-1",
                  isPast && "cursor-not-allowed opacity-25 line-through",
                  day.isSame(selectedDate, "day") && "bg-blue-500 text-white",
                  day.isSame(now, "day") && !day.isSame(selectedDate, "day") && "border border-blue-400",
                )}
                onClick={() => {
                  setSelectedDate(day);
                  setView("time");
                }}
              >
                {day.date()}
              </button>
            );
          })}
        </div>
      </div>
    );
  }

  return (
    <div className="w-80 p-2 text-sm">
      <div className="mb-2 flex items-center justify-between">
        <span className="font-semibold">{selectedDate.isSame(now, "day") ? "Today" : selectedDate.format("MMM D")}</span>
        <button type="button" className="text-xs underline" onClick={() => setView("calendar")}>
          zoom out to pick a date ↓
        </button>
      </div>
      {!providerCode && <div className="opacity-60">Pick a provider first.</div>}
      {providerCode && isLoading && <div className="opacity-60">Loading…</div>}
      {providerCode && !isLoading && slots.length === 0 && (
        <div className="opacity-60">No open times this day.</div>
      )}
      {providerCode && !isLoading && slots.length > 0 && (
        <div className="grid grid-cols-3 gap-1">
          {slots.map((iso) => (
            <button
              key={iso}
              type="button"
              className="rounded border px-1 py-1 hover:bg-blue-100 dark:hover:bg-blue-950"
              onClick={() => onConfirm(dayjs(iso).format("YYYY-MM-DDTHH:mm:ss"))}
            >
              {dayjs(iso).format("h:mm A")}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

export function DateTimePickerPlugin() {
  const [editor] = useLexicalComposerContext();
  const { customers } = useCareApp();
  const [rawText, setRawText] = useState("");
  const [pendingDelete, setPendingDelete] = useState(false);

  useEffect(() => {
    return editor.registerUpdateListener(({ editorState }) => {
      editorState.read(() => setRawText($getRoot().getTextContent()));
    });
  }, [editor]);

  useEffect(() => {
    setPendingDelete(false);
  }, [rawText]);

  const lastNewlineIdx = rawText.lastIndexOf("\n");
  const lastLine = lastNewlineIdx === -1 ? rawText : rawText.slice(lastNewlineIdx + 1);
  const precedingText = lastNewlineIdx === -1 ? "" : rawText.slice(0, lastNewlineIdx + 1);

  const active = findActiveDateTimeSlot(lastLine);
  const isChip = Boolean(active && ISO_DATE_TIME_PATTERN.test(active.tail));

  const tentativeBookingProviderCodes = useMemo(() => {
    const pairs = filterCustomersByBookings(customers, "Tentative", (booking) => [booking.queue_id, booking.pro_code]);
    return Object.fromEntries(pairs.toJS());
  }, [customers]);

  useEffect(() => {
    if (!isChip) return undefined;

    return editor.registerCommand(
      KEY_BACKSPACE_COMMAND,
      (event) => {
        event?.preventDefault();
        if (!pendingDelete) {
          setPendingDelete(true);
          return true;
        }
        selectSuggestion(editor, precedingText + lastLine.slice(0, active.prefixLength));
        setPendingDelete(false);
        return true;
      },
      COMMAND_PRIORITY_HIGH,
    );
  }, [editor, isChip, pendingDelete, precedingText, lastLine, active]);

  if (!active) return null;

  const prefixText = lastLine.slice(0, active.prefixLength);
  const providerCode = resolveProviderCode(active.config, prefixText, tentativeBookingProviderCodes);
  const spacerText = precedingText + prefixText;
  const initialDate = isChip ? dayjs(active.tail) : dayjs();

  return (
    <Popover>
      <DateTimeChipOverlay active={active} isChip={isChip} pendingDelete={pendingDelete} spacerText={spacerText} />
      <PopoverPanel anchor="bottom start" className="pointer-events-auto z-50">
        {({ close }) => (
          <DateTimePickerPanel
            providerCode={providerCode}
            initialDate={initialDate}
            onConfirm={(isoDateTime) => {
              selectSuggestion(editor, precedingText + prefixText + isoDateTime);
              close();
            }}
          />
        )}
      </PopoverPanel>
    </Popover>
  );
}
```

- [ ] **Step 8: Run the test to verify it passes**

Run: `npm test -- DateTimePickerPlugin`
Expected: PASS — 9 examples, 0 failures. If any Headless UI `Popover`/`PopoverButton`/`PopoverPanel` interaction doesn't behave as written here under jsdom (e.g. `PopoverPanel` not rendering until `PopoverButton` is clicked, which the tests already account for via `fireEvent.click` before asserting panel contents — but the exact open/close mechanics may need adjustment), fix during this RED/GREEN loop; the state machine (`active`/`isChip`/`pendingDelete`/provider resolution/`selectSuggestion` calls) is the part that must not change.

- [ ] **Step 9: Re-run Step 1's `DateTimeChipOverlay` test to confirm it's still green**

Run: `npm test -- DateTimeChipOverlay`
Expected: PASS — unaffected by Step 7's changes (imports `DATE_TIME_TEMPLATES` only, not `DateTimePickerPlugin`).

- [ ] **Step 10: Lint**

Run: `npm run lint`
Expected: no errors.

- [ ] **Step 11: Commit**

```bash
git add app/frontend/features/Chat/Box/DateTimeChipOverlay.jsx \
  app/frontend/features/Chat/Box/DateTimePickerPlugin.jsx \
  app/frontend/features/Chat/Box/__tests__/DateTimeChipOverlay.test.jsx \
  app/frontend/features/Chat/Box/__tests__/DateTimePickerPlugin.test.jsx
git commit -m "$(cat <<'EOF'
✨ Add the date/time chip overlay and popup picker

DateTimeChipOverlay detects and renders the book/reschedule date & time
slot as a chip once filled (plain text underneath, matching every other
slot). DateTimePickerPlugin resolves the relevant provider (typed #P text
for book_appointment, tentative-booking lookup for reschedule_booking),
shows today's live availability with a zoom-out month calendar, and writes
the confirmed value back via the existing selectSuggestion mechanism.
Backspace on a filled chip is select-then-delete.
EOF
)"
```

---

### Task 7: Wire into `Pill` + integration smoke test

**Files:**
- Modify: `app/frontend/features/Chat/Box/index.jsx`
- Create: `app/frontend/features/Chat/Box/__tests__/DateTimePickerIntegration.test.jsx`

**Interfaces:**
- Consumes: `DateTimePickerPlugin` (Task 6).

- [ ] **Step 1: Write the failing integration test**

Create `app/frontend/features/Chat/Box/__tests__/DateTimePickerIntegration.test.jsx`:

```javascript
import { act, render, screen } from "@testing-library/react";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { ChatBox } from "../index";
import { CareAppProvider, useCareApp } from "@/features/Chat/CareAppContext";
import { List } from "immutable";

function seedText(text) {
  const { $getRoot } = require("lexical");
  $getRoot.mockReturnValue({ getTextContent: jest.fn(() => text), clear: jest.fn(), append: jest.fn() });
}

function flushUpdateListeners() {
  mockEditor.updateListeners.forEach((l) => {
    act(() => l({ editorState: { read: (fn) => fn() } }));
  });
}

function Harness() {
  const { setCustomers, setProviders } = useCareApp();
  act(() => {
    setCustomers(new List([{ id: "C1", name: "Carl Booking" }]));
    setProviders(new List([{ id: "P1", name: "Alice Cruz", availability: "available" }]));
  });
  return null;
}

describe("ChatBox — date/time picker integration", () => {
  it("renders the date/time picker's ghost hotspot alongside AutocompletePlugin's own ghost text without crashing", () => {
    seedText("book Carl Booking #C1 with Alice Cruz #P1 for ");

    render(
      <CareAppProvider>
        <Harness />
        <ChatBox />
      </CareAppProvider>,
    );
    flushUpdateListeners();

    expect(screen.getByLabelText("Pick a date and time")).toBeInTheDocument();
  });

  it("renders the confirmed chip when the line already has a value", () => {
    seedText("book Carl Booking #C1 with Alice Cruz #P1 for 2026-07-15T14:00:00");

    render(
      <CareAppProvider>
        <Harness />
        <ChatBox />
      </CareAppProvider>,
    );
    flushUpdateListeners();

    expect(screen.getByText(/Jul 15/)).toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `npm test -- DateTimePickerIntegration`
Expected: FAIL — `getByLabelText("Pick a date and time")` finds nothing (the plugin isn't registered in `Pill` yet).

- [ ] **Step 3: Register the plugin in `Pill`**

In `app/frontend/features/Chat/Box/index.jsx`, change:

```javascript
import { AutocompletePlugin } from "./AutocompletePlugin";
import { CyclingPlaceholder } from "./CyclingPlaceholder";
import { SuggestionCards } from "./SuggestionCards";
```

to:

```javascript
import { AutocompletePlugin } from "./AutocompletePlugin";
import { DateTimePickerPlugin } from "./DateTimePickerPlugin";
import { CyclingPlaceholder } from "./CyclingPlaceholder";
import { SuggestionCards } from "./SuggestionCards";
```

Then change:

```javascript
          <div className="relative">
            <AutocompletePlugin
              isTouch={isTouch}
              onActiveChange={(active) => {
                if (placeholderRef.current)
                  placeholderRef.current.style.display = active ? "none" : "";
              }}
            />
            <PlainTextPlugin
```

to:

```javascript
          <div className="relative">
            <AutocompletePlugin
              isTouch={isTouch}
              onActiveChange={(active) => {
                if (placeholderRef.current)
                  placeholderRef.current.style.display = active ? "none" : "";
              }}
            />
            <DateTimePickerPlugin />
            <PlainTextPlugin
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `npm test -- DateTimePickerIntegration`
Expected: PASS — 2 examples, 0 failures.

- [ ] **Step 5: Run the full Chat Box test suite to confirm no regression**

Run: `npm test -- app/frontend/features/Chat/Box`
Expected: PASS — every existing test in this directory (`index.test.jsx`, `SuggestionCards.test.jsx`, `SubmitPlugin.test.jsx`, `useCommandTemplates.test.js`, `useTemplateMatches.test.js`, etc.) still green, plus all new tests from Tasks 4-7.

- [ ] **Step 6: Lint**

Run: `npm run lint`
Expected: no errors.

- [ ] **Step 7: Commit**

```bash
git add app/frontend/features/Chat/Box/index.jsx \
  app/frontend/features/Chat/Box/__tests__/DateTimePickerIntegration.test.jsx
git commit -m "$(cat <<'EOF'
✨ Register DateTimePickerPlugin in the chat box

Final wiring step: renders as a sibling of AutocompletePlugin inside Pill,
same pattern as every other plugin. Completes the booking-agent command
templates feature — book/cancel/reschedule/check-in are now all reachable
via quick commands, with a live-availability picker for the two that need
a date/time.
EOF
)"
```
