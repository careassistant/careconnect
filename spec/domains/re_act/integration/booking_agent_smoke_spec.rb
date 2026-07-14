# frozen_string_literal: true

require "rails_helper"

# Live smoke test against mistral-small-latest; recorded once, replayed offline.
# Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/booking_agent_smoke_spec.rb
RSpec.describe "ReAct BookingAgent smoke", :mistral, vcr: {match_requests_on: %i[method uri]} do
  # Frozen clock (spec/support/re_act_smoke.rb): the goal embeds
  # next_occurring(:monday), so an unfrozen replay drifts away from the
  # cassette's recorded monday as the real calendar advances.
  include_context "ReAct smoke clock"

  let(:account) { create(:account) }
  # Customer::Record#code is derived from the row's raw id (HashID concern), and Postgres
  # sequences advance across process runs even under DatabaseCleaner's transaction
  # strategy — so an auto-assigned id would embed a different code into the LLM prompt
  # on every run. Pinning id: keeps that code (and hence the tool call args a stale
  # cassette response points at) resolvable to *this* run's record.
  #
  # Body still can't be matched even with a pinned customer/provider: book_appointment's
  # response embeds Calendar::Event#hashid (also id-derived) for the newly created event,
  # which flows into the next outgoing request and is unavoidably different every run.
  # Matching on method+uri only is the standard VCR fix for this — single external host,
  # interactions replay in recorded order.
  let!(:carl) { create(:customer_record, id: 900_000_001, name: "Carl Booking") }
  let!(:alice) { create(:provider_profile, :without_default_working_hours, :fixed_code, name: "Alice Cruz") }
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
end
