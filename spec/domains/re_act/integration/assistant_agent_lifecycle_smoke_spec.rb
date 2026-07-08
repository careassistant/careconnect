# frozen_string_literal: true

require "rails_helper"

# Customer/booking lifecycle flows through the root, including both gated
# booking tools (cancel in the full lifecycle, reschedule on its own).
#
# Part of the "ReAct AssistantAgent smoke" family — the shared top-level
# describe string keeps cassette paths stable across the file split; both
# recording and replay run under the frozen ReActSmoke::RECORDED_AT clock
# (spec/support/re_act_smoke.rb). Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/assistant_agent_lifecycle_smoke_spec.rb
RSpec.describe "ReAct AssistantAgent smoke", :mistral, :vcr do
  include_context "ReAct smoke clock"

  let(:account) { create(:account) }

  # Full lifecycle over ONE staff conversation (root AssistantAgent chat), each
  # turn appended as a new user message per the console_chat.rb "ask" convention
  # (config/console_chat.rb) rather than a fresh ReAct.spawn — this is how a real
  # multi-turn staff chat continues. Exercises both confirmable tools two levels
  # deep (update_customer via clerk, cancel_booking via booking — the gate/cascade
  # fires from a grandchild of the root, not the root itself) and the "session"
  # vs. "booking" wording the assistant's role prompt treats as synonyms.
  #
  # customer_records/calendar_events ids are pinned via setval (not a fixed
  # factory id — the customer and the booking are themselves created BY the
  # agent mid-conversation, so there's no factory call to attach an id: to).
  # Without pinning, the code/hashid the recorded cassette's later turns
  # reference (customer_code in update/book, booking_code in cancel) would
  # point at whatever id the LIVE recording run happened to get — replay would
  # then create a same-named but differently-coded record, and the cassette's
  # frozen tool-call args would 404 against it. match_requests_on drops body
  # matching for the same reason as booking_agent_smoke_spec: every turn's
  # outgoing body embeds a previous turn's id-derived code.
  context "with a full create -> update -> book -> list -> cancel -> list lifecycle" do
    let!(:alice) { create(:provider_profile, :without_default_working_hours, :fixed_code, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
    end

    it "creates, updates (confirm), books, lists, cancels (confirm), and lists again",
      vcr: {match_requests_on: %i[method uri]} do
      pin_next_id!("customer_records", 900_000_500)
      chat    = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Create a new customer named Dana Cole. Do not set a phone or email yet.",
        account:
      )
      created = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(created[:status]).to eq(:completed)

      customer = Customer::Record.find_by!(name: "Dana Cole")
      expect(customer.msisdn).to be_blank
      expect(customer.email).to be_blank

      # Gated update — cascades from root (assistant) through clerk before the
      # gate fires, so the root chat itself reports :blocked while clerk holds
      # :awaiting_confirmation; the envelope still resolves pending_tool correctly.
      parked_update = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "Update Dana Cole's phone to +12025550199 and email to dana.cole@example.test."
      )
      expect(parked_update[:status]).to eq(:awaiting_confirmation)
      expect(parked_update[:pending_tool]).to eq("update_customer")
      expect(customer.reload.email).not_to eq("dana.cole@example.test")

      updated = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(updated[:status]).to eq(:completed)
      expect(customer.reload.msisdn).to eq("+12025550199")
      expect(customer.reload.email).to eq("dana.cole@example.test")

      # book_appointment is not confirmable — completes in one turn.
      pin_next_id!("calendar_events", 900_000_600)
      booked = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "Book Dana Cole with provider ##{alice.code} for #{monday.iso8601} at 10am."
      )
      expect(booked[:status]).to eq(:completed)

      booking = Calendar::Event.find_by!(customer:, owner: alice)
      expect(booking).to be_status_tentative

      # "bookings" wording — reads back the same booking just created.
      listed = ReAct.run(chat:, run_at: Time.current.to_f, message: "Show Dana Cole's current bookings.")
      expect(listed[:status]).to eq(:completed)
      expect(tool_observations(chat)).to include(a_string_including(booking.hashid))

      # Gated cancel — cascades from root through booking before the gate fires.
      parked_cancel = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "Cancel Dana Cole's booking with #{alice.full_name} on #{monday.iso8601}."
      )
      expect(parked_cancel[:status]).to eq(:awaiting_confirmation)
      expect(parked_cancel[:pending_tool]).to eq("cancel_booking")
      expect(booking.reload).to be_status_tentative

      cancelled = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(cancelled[:status]).to eq(:completed)
      expect(booking.reload).to be_status_cancelled

      # "session" wording — same underlying record, different word. Proves the
      # assistant (and whichever specialist it routes to) treats "session" and
      # "booking" as the same concept rather than finding nothing / a stale record.
      final = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "Show Dana Cole's cancelled session with #{alice.full_name}."
      )
      expect(final[:status]).to eq(:completed)
      expect(tool_observations(chat)).to include(a_string_including(booking.hashid).and(a_string_matching(/cancel/i)))
    end

    def tool_observations(chat)
      ReAct::Message.where(assistant_chat_id: chat.tree.map(&:id), role: "tool").order(:id).pluck(:content)
    end
  end

  # Reschedule through the root (root -> booking -> list_bookings then
  # reschedule_booking) — the only gated booking tool the full-lifecycle test
  # doesn't drive (it covers update/book/cancel). Codes are given in the goal
  # so the test stays about the reschedule path rather than name resolution;
  # booking still has to discover the booking_code itself via list_bookings.
  context "with an existing booking rescheduled to a new time" do
    let!(:rhea) { create(:customer_record, id: 900_002_000, name: "Rhea Cole") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, :fixed_code, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 2)
      pin_next_id!("calendar_events", 900_002_010)
      Calendar::Event.book!(customer: rhea, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
    end

    it "parks on the reschedule gate, then moves the booking on approve",
      vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Reschedule #{rhea.full_name}'s (##{rhea.code}) booking with " \
              "#{alice.full_name} (##{alice.code}) on #{monday.iso8601} to 2pm the same day.",
        account:
      )

      booking = Calendar::Event.find_by!(customer: rhea, owner: alice)
      parked  = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked[:status]).to eq(:awaiting_confirmation)
      expect(parked[:pending_tool]).to eq("reschedule_booking")
      expect(booking.reload.starts_at.hour).to eq(10)

      confirmed = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(confirmed[:status]).to eq(:completed)
      expect(booking.reload.starts_at.hour).to eq(14)
      expect(booking).to be_status_tentative
    end
  end
end
