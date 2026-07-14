# Booking Check-In Tool Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give `ReAct::BookingAgent` a `check_in_booking` tool that transitions a tentative booking scheduled for today into `status: :upcoming` with `checkin_at` stamped, making it visible in today's walk-in queue for `SessionAgent`.

**Architecture:** A new `ReAct::Tools::CheckInBooking < ReAct::Domain::Ports::Tool`, shaped exactly like the existing `CancelBooking`/`BookAppointment` tools (`Dry::Monads[:result]`, `Broadcasts`, `BookingHelpers`), registered on `BookingAgent`. No schema change — `checkin_at` already exists on `calendar_events`, unused until now.

**Tech Stack:** Ruby on Rails, RSpec, Dry::Monads, the `ReAct::Domain::Ports::Tool` port contract.

Design doc: `docs/superpowers/specs/2026-07-13-booking-checkin-tool-design.md`

## Global Constraints

- No database migration — `checkin_at` (datetime) already exists on `calendar_events`.
- Tool is **not confirmable** (`confirmable?` stays at the `Tool` base default of `false`) — additive, matches `book_appointment`/`queue_customer`.
- Check-in only applies to a booking whose `starts_at.to_date == Date.current` — "today only," no early/late check-in.
- No new `Calendar::Event` instance method — the two-field transition (`status`, `checkin_at`) is inlined in the tool's `#call`, matching `CancelBooking`'s directness (single call site, YAGNI).
- All Ruby commands are prefixed with `with-rvm` (this machine sources RVM via that wrapper, per project convention).
- Run `with-rvm bundle exec rubocop <changed files>` at the end of every task and fix any offenses before committing.
- Every commit message is prefixed `✨` (feature), matching this repo's gitmoji convention, and must NOT include a `Co-Authored-By` trailer.

---

### Task 1: `ReAct::Tools::CheckInBooking` tool + spec + docs

**Files:**
- Create: `app/domains/re_act/agents/tools/check_in_booking.rb`
- Create: `spec/domains/re_act/agents/tools/check_in_booking_spec.rb`
- Modify: `app/domains/calendar/ARCHITECTURE.md:15-22,160,258-274`

**Interfaces:**
- Consumes: `ReAct::Domain::Ports::Tool` (base class, `app/domains/re_act/services/domain/ports/tool.rb`); `ReAct::Tools::Broadcasts#broadcast_customer/#broadcast_provider/#broadcast_session` (`app/domains/re_act/agents/tools/broadcasts.rb`); `ReAct::Tools::BookingHelpers#find_booking` (`app/domains/re_act/agents/tools/booking_helpers.rb`); `Calendar::Event#status_tentative?`, `#update!(status:, checkin_at:)`, `#hashid`, `#customer_code`, `#customer_full_name`, `#checkin_at`, `#starts_at`, `#customer`, `#owner` (`app/domains/calendar/models/event.rb`).
- Produces: `ReAct::Tools::CheckInBooking#name -> "check_in_booking"`; `#call(context:, booking_code:) -> Dry::Monads::Result` — `Success({booking_code:, customer_code:, checkin_at:, summary:})` or `Failure[:tool_error, message]`. Task 2 registers this class on `BookingAgent`.

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/re_act/agents/tools/check_in_booking_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::CheckInBooking do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable (additive, low-stakes arrival marking)" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:today_starts_at) { Time.zone.now.change(hour: 14) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Date.current.wday, opening: 9, closing: 17, slots: 1)
    end

    let!(:booking) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: today_starts_at) }

    it "checks in a tentative booking scheduled today" do
      result = tool.call(context: tool_context, booking_code: booking.hashid)

      expect(result).to be_success
      booking.reload
      expect(booking).to be_status_upcoming
      expect(booking.checkin_at).to be_present
      expect(result.value![:booking_code]).to eq(booking.hashid)
      expect(result.value![:customer_code]).to eq(carl.code)
      expect(result.value![:checkin_at]).to eq(booking.checkin_at.iso8601)
      expect(result.value![:summary]).to match(/Carl Booking/)
    end

    it "broadcasts the customer, provider, and session" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      allow(tool).to receive(:broadcast_session)

      tool.call(context: tool_context, booking_code: booking.hashid)

      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
      expect(tool).to have_received(:broadcast_session).with(booking)
    end

    it "returns a failure for an unknown booking_code" do
      result = tool.call(context: tool_context, booking_code: "QZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no booking found for code 'QZZZZZ'"])
    end

    it "returns a failure for a non-tentative booking" do
      booking.status_cancelled!
      result = tool.call(context: tool_context, booking_code: booking.hashid)
      expect(result).to eq(Failure[:tool_error, "booking '#{booking.hashid}' is cancelled, not check-in eligible"])
    end

    it "returns a failure for a booking scheduled on another day" do
      future_date = Date.current + 3.days
      create(:calendar_working_hour, owner: alice, wday: future_date.wday, opening: 9, closing: 17, slots: 1)
      future_booking = Calendar::Event.book!(
        customer: create(:customer_record),
        provider: alice,
        starts_at: future_date.in_time_zone.change(hour: 10)
      )

      result = tool.call(context: tool_context, booking_code: future_booking.hashid)
      expect(result).to eq(
        Failure[:tool_error, "booking '#{future_booking.hashid}' is scheduled for #{future_date}, not today"]
      )
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/check_in_booking_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::CheckInBooking`

- [ ] **Step 3: Write the tool implementation**

Create `app/domains/re_act/agents/tools/check_in_booking.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class CheckInBooking < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include BookingHelpers

      def name = "check_in_booking"

      def description
        "Check in a customer who has arrived for today's booking, moving it into today's walk-in queue."
      end

      def schema
        {booking_code: {type: :string, description: "Booking code (e.g. Qabc123)", required: true}}
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, booking_code:)
        event = find_booking(booking_code)
        return Failure[:tool_error, "no booking found for code '#{booking_code}'"] unless event
        unless event.status_tentative?
          return Failure[:tool_error, "booking '#{booking_code}' is #{event.status}, not check-in eligible"]
        end
        unless event.starts_at.to_date == Date.current
          return Failure[
            :tool_error,
            "booking '#{booking_code}' is scheduled for #{event.starts_at.to_date}, not today"
          ]
        end

        event.update!(status: :upcoming, checkin_at: Time.zone.now)
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)
        broadcast_session(event)

        Success(
          {
            booking_code: event.hashid,
            customer_code: event.customer_code,
            checkin_at: event.checkin_at.iso8601,
            summary: "Checked in #{event.customer_full_name} — now in today's queue"
          }
        )
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Lint/UnusedMethodArgument
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/check_in_booking_spec.rb`
Expected: PASS — all examples green, including the shared `"a ReAct tool port"` examples.

- [ ] **Step 5: Update `checkin_at` documentation in the Calendar domain's ARCHITECTURE.md**

`app/domains/calendar/ARCHITECTURE.md` currently documents `checkin_at` as unused and shows two `stateDiagram-v2` blocks with no `tentative → upcoming` edge. Now that it's wired, fix both.

Replace (around line 160, the `checkin_at` table row):

```
| `checkin_at` | `datetime` | Check-in timestamp (reserved, not currently used in queue flow) |
```

with:

```
| `checkin_at` | `datetime` | Check-in timestamp — set when a tentative booking is checked in via the check-in tool, transitioning it to `upcoming` |
```

Replace the first diagram (around lines 15-22):

```
```mermaid
stateDiagram-v2
    [*] --> tentative : scheduled (future)
    [*] --> upcoming  : Queue Tool
    upcoming   --> in_session : StartSession Tool
    upcoming   --> cancelled  : cancel
    in_session --> occured    : FinishSession Tool
```
```

with:

```
```mermaid
stateDiagram-v2
    [*]        --> tentative  : scheduled (future)
    [*]        --> upcoming   : Queue Tool
    tentative  --> upcoming   : Check-In Tool
    upcoming   --> in_session : StartSession Tool
    upcoming   --> cancelled  : cancel
    in_session --> occured    : FinishSession Tool
```
```

Replace the second diagram + notes (around lines 258-274):

```
```mermaid
stateDiagram-v2
    [*]        --> tentative  : scheduled (not yet checked in)
    [*]        --> upcoming   : Queue Tool
    upcoming   --> in_session : StartSession Tool
    upcoming   --> cancelled  : cancel
    in_session --> occured    : FinishSession Tool

    note right of tentative
        Reserved for future
        appointment flow
    end note
    note right of occured
        ends_at = now
        duration recomputed
    end note
```
```

with:

```
```mermaid
stateDiagram-v2
    [*]        --> tentative  : scheduled (not yet checked in)
    [*]        --> upcoming   : Queue Tool
    tentative  --> upcoming   : Check-In Tool
    upcoming   --> in_session : StartSession Tool
    upcoming   --> cancelled  : cancel
    in_session --> occured    : FinishSession Tool

    note right of tentative
        checkin_at set on
        transition to upcoming
    end note
    note right of occured
        ends_at = now
        duration recomputed
    end note
```
```

- [ ] **Step 6: Rubocop the new file**

Run: `with-rvm bundle exec rubocop app/domains/re_act/agents/tools/check_in_booking.rb spec/domains/re_act/agents/tools/check_in_booking_spec.rb`
Expected: `no offenses detected`. Fix any offenses and re-run before continuing.

- [ ] **Step 7: Commit**

```bash
git add app/domains/re_act/agents/tools/check_in_booking.rb \
  spec/domains/re_act/agents/tools/check_in_booking_spec.rb \
  app/domains/calendar/ARCHITECTURE.md
git commit -m "$(cat <<'EOF'
✨ Add check_in_booking tool for transitioning tentative bookings to today's queue

Activates the previously-unused checkin_at column: a tentative booking
scheduled for today can now be checked in, moving it to status upcoming
so SessionAgent's queue tools can pick it up.
EOF
)"
```

---

### Task 2: Wire `check_in_booking` into `BookingAgent` and root routing

**Files:**
- Modify: `app/domains/re_act/agents/booking_agent.rb`
- Modify: `app/domains/re_act/agents/assistant_agent.rb:188-192`
- Modify: `spec/domains/re_act/agents/booking_agent_spec.rb:11-18`

**Interfaces:**
- Consumes: `ReAct::Tools::CheckInBooking` from Task 1.
- Produces: `ReAct::BookingAgent.config.tools` includes a tool named `"check_in_booking"`; `ReAct::BookingAgent.config.role_prompt` mentions `check_in_booking`; `ReAct::AssistantAgent`'s `BookingAgent` sub-agent routing description mentions check-in.

- [ ] **Step 1: Update the failing assertion in `booking_agent_spec.rb`**

In `spec/domains/re_act/agents/booking_agent_spec.rb`, the `.config` tool-list assertion currently reads:

```ruby
    expect(config.tools.map(&:name)).to contain_exactly(
      "book_appointment",
      "cancel_booking",
      "reschedule_booking",
      "list_available_slots",
      "list_available_providers",
      "query"
    )
```

Change it to:

```ruby
    expect(config.tools.map(&:name)).to contain_exactly(
      "book_appointment",
      "cancel_booking",
      "reschedule_booking",
      "check_in_booking",
      "list_available_slots",
      "list_available_providers",
      "query"
    )
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/booking_agent_spec.rb`
Expected: FAIL — the `contain_exactly` assertion is missing `"check_in_booking"` from the actual tool list.

- [ ] **Step 3: Register the tool and update the agent description**

In `app/domains/re_act/agents/booking_agent.rb`, change:

```ruby
    description "Books, cancels, and reschedules customer appointments with providers; checks availability."
```

to:

```ruby
    description "Books, cancels, reschedules, and checks in customer appointments with providers; checks availability."
```

And change:

```ruby
    tool Tools::BookAppointment.new
    tool Tools::CancelBooking.new
    tool Tools::RescheduleBooking.new
    tool Tools::ListAvailableSlots.new
    tool Tools::ListAvailableProviders.new
    tool Tools::Query.new(models: %w[sessions])
```

to:

```ruby
    tool Tools::BookAppointment.new
    tool Tools::CancelBooking.new
    tool Tools::RescheduleBooking.new
    tool Tools::CheckInBooking.new
    tool Tools::ListAvailableSlots.new
    tool Tools::ListAvailableProviders.new
    tool Tools::Query.new(models: %w[sessions])
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/booking_agent_spec.rb`
Expected: PASS.

- [ ] **Step 5: Update the role prompt**

Still in `app/domains/re_act/agents/booking_agent.rb`, change the `Q → booking` line:

```ruby
        Q → booking  (e.g. #Qabc123 → booking_code argument for cancel/reschedule)
```

to:

```ruby
        Q → booking  (e.g. #Qabc123 → booking_code argument for cancel/reschedule/check-in)
```

Change the "## Cancelling & rescheduling" section (and insert a new "## Checking in" section right after it, before "## Conflict handling"):

```ruby
      ## Cancelling & rescheduling
      cancel_booking and reschedule_booking need a REAL booking_code from a tool
      result — never invent one, even one shaped like a real code or copied from a
      schema example. If the request doesn't state one verbatim, call query filtered
      to the customer first and take the code column from its result.

      ## Conflict handling
```

to:

```ruby
      ## Cancelling, rescheduling & checking in
      cancel_booking, reschedule_booking, and check_in_booking need a REAL booking_code
      from a tool result — never invent one, even one shaped like a real code or copied
      from a schema example. If the request doesn't state one verbatim, call query
      filtered to the customer first and take the code column from its result.

      ## Checking in
      check_in_booking marks a customer as arrived, moving a booking scheduled for
      TODAY into today's walk-in queue. It only works same-day — if the named booking
      is for another date, finish and say the customer should check in on the day of
      the appointment. Once checked in, the record is queue-visible for other staff;
      your job stops at reporting the check-in, not starting or finishing the
      resulting session.

      ## Conflict handling
```

Change the "## Rules" section:

```ruby
      ## Rules
      - Booking is additive — call book_appointment directly, no need to ask permission first.
      - Cancelling and rescheduling are gated by the system separately from your reasoning —
        never ask for confirmation yourself.
```

to:

```ruby
      ## Rules
      - Booking is additive — call book_appointment directly, no need to ask permission first.
      - Checking in is additive — call check_in_booking directly, no need to ask permission
        first. Only a booking scheduled for TODAY can be checked in.
      - Cancelling and rescheduling are gated by the system separately from your reasoning —
        never ask for confirmation yourself.
```

- [ ] **Step 6: Update root routing description in `assistant_agent.rb`**

In `app/domains/re_act/agents/assistant_agent.rb`, change:

```ruby
    sub_agent BookingAgent.agent_name,
      description: "Delegates future appointment booking, cancellation, rescheduling, " \
                   "and provider availability lookups for one customer/provider pair. " \
                   "Provide the customer code, provider code, and the " \
                   "requested date/time or action."
```

to:

```ruby
    sub_agent BookingAgent.agent_name,
      description: "Delegates future appointment booking, cancellation, rescheduling, " \
                   "check-in (marking a customer arrived for today's booking), and " \
                   "provider availability lookups for one customer/provider pair. Provide " \
                   "the customer code, provider code, and the requested date/time or action."
```

- [ ] **Step 7: Run the full agent spec suite to verify nothing else broke**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/booking_agent_spec.rb spec/domains/re_act/agents/assistant_agent_spec.rb spec/domains/re_act/agents/registry_spec.rb`
Expected: PASS — all examples green. (`assistant_agent_spec.rb`'s sub-agent description assertions only check `be_present`/substring inclusion of the agent name, not the BookingAgent description's exact text, so they should be unaffected.)

- [ ] **Step 8: Rubocop the changed files**

Run: `with-rvm bundle exec rubocop app/domains/re_act/agents/booking_agent.rb app/domains/re_act/agents/assistant_agent.rb spec/domains/re_act/agents/booking_agent_spec.rb`
Expected: `no offenses detected`. Fix any offenses and re-run before continuing.

- [ ] **Step 9: Commit**

```bash
git add app/domains/re_act/agents/booking_agent.rb \
  app/domains/re_act/agents/assistant_agent.rb \
  spec/domains/re_act/agents/booking_agent_spec.rb
git commit -m "$(cat <<'EOF'
✨ Wire check_in_booking into BookingAgent and root routing

BookingAgent can now check in a customer who has arrived for today's
booking; the root's sub-agent routing description is updated so
"customer arrived" style requests delegate here instead of to SessionAgent.
EOF
)"
```

---

### Task 3: Live-LLM smoke test for the check-in flow

**Files:**
- Modify: `spec/domains/re_act/integration/booking_agent_smoke_spec.rb`

**Interfaces:**
- Consumes: `ReAct.spawn(ReAct::BookingAgent, goal:, account:)`, `ReAct.run(chat:, run_at:)` (already used by the existing example in this file); `ReActSmoke#pin_next_id!(table, id)` and the `"ReAct smoke clock"` shared context (`spec/support/re_act_smoke.rb`); `Calendar::Event.book!` and `#status_upcoming?`/`#checkin_at` from Task 1's transition.

This task requires a live call to the Mistral API to record a new VCR cassette interaction. If no API credentials are configured in this environment, stop after Step 1 and hand off to the user to run Steps 2-3 — do not fabricate a cassette file.

- [ ] **Step 1: Add the new smoke example**

In `spec/domains/re_act/integration/booking_agent_smoke_spec.rb`, add a second working-hour `before` hook and a new example, right after the existing `it "books an appointment..."` block (still inside the same `RSpec.describe` block, reusing its `account`/`carl`/`alice` lets):

```ruby
  before { create(:calendar_working_hour, owner: alice, wday: Date.current.wday, opening: 9, closing: 17, slots: 1) }

  it "checks in a customer who has arrived for today's booking" do
    pin_next_id!("calendar_events", 900_000_101)
    booking = Calendar::Event.book!(customer: carl, provider: alice, starts_at: Time.zone.now.change(hour: 10))

    goal = "Customer ##{carl.code} has arrived for booking ##{booking.hashid}. Check them in."
    chat = ReAct.spawn(ReAct::BookingAgent, goal:, account:)

    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(booking.reload).to be_status_upcoming
    expect(booking.checkin_at).to be_present
  end
```

Place the new `before` hook directly below the existing one (`before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], ...) }`) — both hooks run for every example in the file; the extra row is harmless for the pre-existing "books an appointment" example.

- [ ] **Step 2: Record the cassette against the live API**

This project's Mistral-small orchestration has a known sensitivity: small
role-prompt wording changes can flip behavior (e.g. triggering a text
question instead of a direct tool call). Task 2 added new role-prompt
sections, so treat this recording as validating that prompt change, not
just plumbing. Re-run this step 2-3 times with the goal text varied
slightly (e.g. "Carl has arrived for his appointment, check him in" /
"Check in booking #<code>") to confirm `check_in_booking` fires reliably
before settling on the final recorded cassette — keep only the recording
that best represents the intended phrasing.

Run: `RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral spec/domains/re_act/integration/booking_agent_smoke_spec.rb`
Expected: PASS, and a new cassette directory `spec/cassettes/re_act_booking_agent_smoke/checks_in_a_customer_who_has_arrived_for_today_s_booking/` is created. If the run fails because the model didn't call `check_in_booking` as expected, inspect the recorded cassette's request/response bodies, adjust the `goal` wording in Step 1 to be more explicit (e.g. name the tool's purpose more directly), delete the partial cassette, and re-record.

- [ ] **Step 3: Replay offline to confirm the cassette is stable**

Run: `with-rvm bin/rspec --tag mistral spec/domains/re_act/integration/booking_agent_smoke_spec.rb`
Expected: PASS, with no `RERECORD_CASSETTES` env var set (pure cassette replay, no live network call).

- [ ] **Step 4: Rubocop the changed file**

Run: `with-rvm bundle exec rubocop spec/domains/re_act/integration/booking_agent_smoke_spec.rb`
Expected: `no offenses detected`. Fix any offenses and re-run before continuing.

- [ ] **Step 5: Commit**

```bash
git add spec/domains/re_act/integration/booking_agent_smoke_spec.rb \
  spec/cassettes/re_act_booking_agent_smoke/
git commit -m "$(cat <<'EOF'
✨ Add live smoke coverage for the booking check-in flow

Extends the existing BookingAgent smoke spec with a recorded
mistral-small-latest cassette proving the agent calls check_in_booking
end-to-end for a same-day booking.
EOF
)"
```
