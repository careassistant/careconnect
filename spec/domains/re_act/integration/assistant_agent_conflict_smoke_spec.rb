# frozen_string_literal: true

require "rails_helper"

# Conflict handling through the root: booking's own alternate-slot recovery,
# the busy-provider fallback for starting a walk-in session (with and without
# a free alternative), and the two non-conflict cases — queueing behind a busy
# provider is normal queue behavior, and a FUTURE booking with a busy-right-now
# provider is no conflict at all.
#
# Part of the "ReAct AssistantAgent smoke" family — the shared top-level
# describe string keeps cassette paths stable across the file split; both
# recording and replay run under the frozen ReActSmoke::RECORDED_AT clock
# (spec/support/re_act_smoke.rb). Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/assistant_agent_conflict_smoke_spec.rb
RSpec.describe "ReAct AssistantAgent smoke", :mistral, :vcr do
  include_context "ReAct smoke clock"

  let(:account) { create(:account) }

  # Booking conflict fallback (root -> booking -> book_appointment reports a
  # slot_limit conflict -> list_available_slots -> propose an alternate time).
  # BookingAgent's role prompt has carried this instruction since it was
  # written, but no smoke test proved it live end-to-end — v3's closest
  # analog tests a busy-PROVIDER walk-in fallback (a different flow, today's
  # queue not a future appointment), so this is new coverage, not a port.
  context "with a booking conflict that falls back to an alternate slot" do
    let!(:carl) { create(:customer_record, id: 900_001_300, name: "Carl Booking") }
    let!(:dana) { create(:customer_record, id: 900_001_301, name: "Dana Booked") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, :fixed_code, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
      Calendar::Event.book!(customer: dana, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
    end

    it "recovers from the conflict by finding and booking an alternate open slot",
      vcr: {match_requests_on: %i[method uri]} do
      chat   = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Book #{carl.full_name} (##{carl.code}) with #{alice.full_name} (##{alice.code}) " \
              "for #{monday.iso8601} at 10am.",
        account:
      )
      booked = ReAct.run(chat:, run_at: Time.current.to_f)

      # book_appointment is not confirmable — completes in one turn. Since booking is
      # additive per BookingAgent's role prompt, on a slot_limit conflict it calls
      # list_available_slots and books a different open time directly rather than
      # stopping to ask — no need to force a second turn to get a real booking.
      expect(booked[:status]).to eq(:completed)
      event = Calendar::Event.where(customer: carl, owner: alice).sole
      expect(event.starts_at.to_date).to eq(monday)
      expect(event.starts_at.hour).not_to eq(10)
    end
  end

  # Busy-provider fallback for a walk-in session. find_provider already reports
  # currently_busy/next_free_at (root -> clerk), so root discovers the conflict
  # before ever attempting to start anything, delegates once more to session to
  # list who's actually free (session -> list_available_providers), and asks the
  # staff member to confirm the one alternative via ask_user before proceeding.
  # Distinct from the booking conflict fallback above: booking auto-books the
  # alternate slot itself (queueing/booking is additive, no confirmation needed
  # either way), while session's start_queued_session is a confirmable write —
  # the model can't silently swap providers on its own, so a second, separate
  # confirmation (this time the system's own gate) still follows once the
  # staff member picks the alternative.
  context "with a busy named provider and one available alternative for a walk-in session" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }
    let!(:priya) { create(:provider_profile, code: "P77QRS", name: "Priya Patel") }
    # Provider::Profile#code hashes full_name + birth_date, not id — an explicit
    # code: (same technique as :fixed_code/priya above) keeps it deterministic
    # across a recording vs. replay run.
    let!(:dana) { create(:provider_profile, code: "P55DNA", name: "Dana Ruiz") }
    let!(:haircut) { create(:catalog_service, code: "SVC-HAIRCUT3", name: "Haircut") }
    let!(:cashier) { create(:commerce_cashier, account:) }
    let!(:eli) { create(:customer_record, id: 900_001_600, name: "Eli Fox") }
    let!(:busy_one) { create(:customer_record, name: "Busy One") }
    let!(:busy_two) { create(:customer_record, name: "Busy Two") }

    before do
      # Pinned once, before ANY calendar_events row in this example, so the two busy
      # sessions below and Eli's own queued event all land at deterministic ids —
      # setval bypasses transaction rollback in Postgres, so re-pinning to the same
      # fixed id after other rows already consumed it (auto-incremented) would collide
      # with those rows on a later run.
      pin_next_id!("calendar_events", 900_005_000)
      Calendar::Event.enqueue_and_start!(customer: busy_one, provider: alice, title: "Haircut")
      Calendar::Event.enqueue_and_start!(customer: busy_two, provider: priya, title: "Haircut")
    end

    it "reports the conflict, confirms the free alternative, then starts the session under it",
      vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(
        ReAct::AssistantAgent, goal: "Start Eli Fox's Haircut with Alice Cruz.", account:
      )

      # Alice is named but busy — root discovers this from clerk's own provider lookup
      # (find_provider reports currently_busy/next_free_at), finds Dana is the one free
      # alternative via a session delegation, and asks before ever attempting to start
      # anything — so this first run never reaches a gated tool at all.
      conflict = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(conflict[:status]).to eq(:awaiting_input)
      expect(conflict[:message]).to match(/Dana/i)
      expect(Calendar::Event.status_in_session.where(customer: eli)).not_to exist

      parked_switch = ReAct.run(chat:, run_at: Time.current.to_f, message: "Yes, start with Dana Ruiz.")
      expect(parked_switch[:status]).to eq(:awaiting_confirmation)
      expect(parked_switch[:pending_tool]).to eq("start_queued_session")

      switched = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(switched[:status]).to eq(:completed)
      expect(Calendar::Event.status_in_session.find_by(customer: eli, owner: dana)).to be_present
      expect(Calendar::Event.status_in_session.where(customer: eli, owner: alice)).not_to exist
    end
  end

  # Same busy-provider discovery as above, but with NO free alternative at all —
  # list_available_providers returns a Failure (list_available_providers_spec.rb
  # covers that in isolation; this is the first place it's exercised end-to-end
  # through the agent tree). Per AssistantAgent's role prompt, with nothing to
  # offer instead there's nothing to confirm either: root proceeds with the
  # ORIGINAL request and provider unchanged, and the customer ends up queued
  # (status_upcoming) behind the very provider they asked for, not started.
  # The mechanics vary by recording: session may attempt the gated
  # start_queued_session (park -> approve -> busy-fail -> queue), or queue
  # directly when the root's goal already carries the role's queue-if-busy
  # fallback (deepseek-v4-pro does the latter) — the assertion is on the
  # outcome, approving a gate only if one parks.
  context "with every provider busy and no available alternative for a walk-in session" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }
    let!(:priya) { create(:provider_profile, code: "P77QRS", name: "Priya Patel") }
    let!(:dana) { create(:provider_profile, code: "P55DNA", name: "Dana Ruiz") }
    let!(:haircut) { create(:catalog_service, code: "SVC-HAIRCUT4", name: "Haircut") }
    let!(:cashier) { create(:commerce_cashier, account:) }
    let!(:eli) { create(:customer_record, id: 900_001_700, name: "Eli Fox") }
    let!(:busy_one) { create(:customer_record, name: "Busy One") }
    let!(:busy_two) { create(:customer_record, name: "Busy Two") }
    let!(:busy_three) { create(:customer_record, name: "Busy Three") }

    before do
      pin_next_id!("calendar_events", 900_006_000)
      Calendar::Event.enqueue_and_start!(customer: busy_one, provider: alice, title: "Haircut")
      Calendar::Event.enqueue_and_start!(customer: busy_two, provider: priya, title: "Haircut")
      Calendar::Event.enqueue_and_start!(customer: busy_three, provider: dana, title: "Haircut")
    end

    it "queues the customer behind the requested provider instead of offering an alternative",
      vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(
        ReAct::AssistantAgent, goal: "Start Eli Fox's Haircut with Alice Cruz.", account:
      )

      envelope = ReAct.run(chat:, run_at: Time.current.to_f)
      if envelope[:status] == :awaiting_confirmation
        expect(envelope[:pending_tool]).to eq("start_queued_session")
        envelope = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      end

      expect(envelope[:status]).to eq(:completed)
      expect(Calendar::Event.status_upcoming.find_by(customer: eli, owner: alice)).to be_present
      expect(Calendar::Event.status_in_session.where(customer: eli)).not_to exist
    end
  end

  # The non-conflict twin of the two contexts above: an explicit QUEUE request
  # for a busy provider is normal queue behavior (the role prompt scopes the
  # conflict steps to starting a session right now), so the root delegates
  # straight through — no list_available_providers detour, no ask_user — and
  # the customer simply waits in the named provider's line.
  context "with a queue request for a busy provider" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "SVC-HAIRCUT5", name: "Haircut") }
    let!(:eli) { create(:customer_record, id: 900_002_300, name: "Eli Fox") }
    let!(:busy_one) { create(:customer_record, name: "Busy One") }

    before do
      pin_next_id!("calendar_events", 900_007_000)
      Calendar::Event.enqueue_and_start!(customer: busy_one, provider: alice, title: "Haircut")
    end

    it "queues the customer behind the busy provider without offering an alternative",
      vcr: {match_requests_on: %i[method uri]} do
      chat     = ReAct.spawn(
        ReAct::AssistantAgent, goal: "Queue Eli Fox for a Haircut with Alice Cruz.", account:
      )
      envelope = ReAct.run(chat:, run_at: Time.current.to_f)

      expect(envelope[:status]).to eq(:completed)
      expect(Calendar::Event.status_upcoming.find_by(customer: eli, owner: alice)).to be_present
      expect(Calendar::Event.status_in_session.where(customer: eli)).not_to exist
    end
  end

  # The BOOKING twin of the queue-request context above. Clerk's name resolution
  # always reports currently_busy when it's true (its role prompt forbids
  # dropping it), so a booking request naming a provider who is mid-session
  # RIGHT NOW exercises the root's guard directly: the conflict steps apply only
  # to starting a session now — busy-now is irrelevant to a future appointment.
  # The root must resolve both names through clerk, see currently_busy on the
  # provider, and still delegate straight to booking: no list-available-providers
  # detour through session, no ask_user about switching, booked as requested.
  context "with a booking request for a provider who is busy right now" do
    let!(:alice) { create(:provider_profile, :without_default_working_hours, :fixed_code, name: "Alice Cruz") }
    let!(:carl) { create(:customer_record, id: 900_002_400, name: "Carl Booking") }
    let!(:busy_one) { create(:customer_record, name: "Busy One") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before do
      # Monday hours host the future booking; today's hours (WDAY matches Ruby's
      # Date#wday) let the walk-in busy session pass the :queue save context's
      # working-hour validation under the frozen smoke clock.
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
      create(:calendar_working_hour, owner: alice, wday: Date.current.wday, opening: 9, closing: 17, slots: 1)
      pin_next_id!("calendar_events", 900_008_000)
      Calendar::Event.enqueue_and_start!(customer: busy_one, provider: alice, title: "Haircut")
    end

    it "books the future appointment without running the busy-provider conflict steps",
      vcr: {match_requests_on: %i[method uri]} do
      chat     = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Book Carl Booking with Alice Cruz for #{monday.iso8601} at 10am.",
        account:
      )
      envelope = ReAct.run(chat:, run_at: Time.current.to_f)

      # Completed in a single run: booking is additive (never gated), and the
      # conflict steps never fired — no session delegation to list alternatives,
      # no ask_user about switching away from Alice.
      expect(envelope[:status]).to eq(:completed)
      expect(ReAct::ToolCall.where(name: %w[ask_user session])).not_to exist

      event = Calendar::Event.where(customer: carl, owner: alice).sole
      expect(event.starts_at.to_date).to eq(monday)
      expect(event.starts_at.hour).to eq(10)
      expect(Calendar::Event.status_in_session.where(customer: carl)).not_to exist
    end
  end
end
