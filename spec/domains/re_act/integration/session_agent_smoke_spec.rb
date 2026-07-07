# frozen_string_literal: true

require "rails_helper"

# Live smoke test against mistral-small-latest; recorded once, replayed offline.
# Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/session_agent_smoke_spec.rb
#
# Body matching is dropped (same reasoning as booking_agent_smoke_spec/
# assistant_agent_smoke_spec): each turn's outgoing body embeds the previous
# turn's id-derived session_code, which is unavoidably different across runs
# unless pinned via setval — done here for calendar_events since the queued
# session is created BY the agent mid-conversation, so there's no factory
# call to attach an id: to directly.
RSpec.describe "ReAct SessionAgent smoke", :mistral, vcr: {match_requests_on: %i[method uri]} do
  let(:account) { create(:account) }
  let!(:cashier) { create(:commerce_cashier, account:) }
  let!(:fiona) { create(:customer_record, id: 900_000_700, name: "Fiona Reyes") }
  let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }
  let!(:massage) { create(:catalog_service, code: "SVC-MASSAGE", name: "Massage") }

  def pin_next_id!(table, id)
    ActiveRecord::Base.connection.execute(
      "SELECT setval(pg_get_serial_sequence('#{table}', 'id'), #{id}, false)"
    )
  end

  it "queues, starts (confirm), and finishes (confirm) a walk-in session" do
    pin_next_id!("calendar_events", 900_000_800)
    chat   = ReAct.spawn(
      ReAct::SessionAgent,
      goal: "Queue customer ##{fiona.code} under provider ##{alice.code}.",
      account:
    )
    queued = ReAct.run(chat:, run_at: Time.current.to_f)
    expect(queued[:status]).to eq(:completed)

    event = Calendar::Event.status_upcoming.find_by!(customer: fiona, owner: alice)

    # Gated start — creates the order + starts billing, so it's confirmable.
    chat.messages.by(:user).create!(
      content: "Start #{fiona.full_name}'s session ##{event.hashid} with service ##{massage.code}."
    )
    parked_start = ReAct.run(chat:, run_at: Time.current.to_f)
    expect(parked_start[:status]).to eq(:awaiting_confirmation)
    expect(parked_start[:pending_tool]).to eq("start_queued_session")
    expect(event.reload).to be_status_upcoming

    started = ReAct.run(chat:, run_at: Time.current.to_f, decision: "approve")
    expect(started[:status]).to eq(:completed)
    expect(event.reload).to be_status_in_session
    order   = Commerce::Order.find_by!(created_by: event)
    expect(order).to be_in_progress

    # Gated finish — closes billing, so it's confirmable too.
    chat.messages.by(:user).create!(content: "Finish session ##{event.hashid}.")
    parked_finish = ReAct.run(chat:, run_at: Time.current.to_f)
    expect(parked_finish[:status]).to eq(:awaiting_confirmation)
    expect(parked_finish[:pending_tool]).to eq("finish_session")
    expect(event.reload).to be_status_in_session

    finished = ReAct.run(chat:, run_at: Time.current.to_f, decision: "approve")
    expect(finished[:status]).to eq(:completed)
    expect(event.reload).to be_status_occured
    expect(order.reload).not_to be_in_progress
  end
end
