# frozen_string_literal: true

require "rails_helper"

# Live smoke test pinning the confirmation-gate round trip (spec §9.2) for a
# real gated tool (update_customer), not just ReActDemo's ArchiveTool. Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/clerk_agent_cascade_spec.rb
RSpec.describe "ReAct ClerkAgent cascade", :mistral, :vcr do
  let(:account) { create(:account) }
  # Customer::Record#code is derived from the row's raw id (HashID concern), and Postgres
  # sequences advance across process runs even under DatabaseCleaner's transaction
  # strategy — so an auto-assigned id would embed a different code into the LLM prompt
  # on every run, breaking cassette replay. Pin id: (distinct from booking_agent_smoke_spec's
  # 900_000_001, though transaction isolation should already prevent any collision).
  let!(:john) { create(:customer_record, id: 900_000_002, name: "John Smith") }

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
