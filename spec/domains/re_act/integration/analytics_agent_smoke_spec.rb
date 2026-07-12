# frozen_string_literal: true

require "rails_helper"

# Live smoke test; recorded once, replayed offline. Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/analytics_agent_smoke_spec.rb
#
# Tools::Analyze's result carries `recorded_at` (a live Time.current.iso8601
# stamp on every call). That result is echoed back as a tool message in the
# *next* outgoing request body, so the second request's body carries a live
# timestamp that never matches what was recorded — the same "id-derived
# volatile field in the body" problem as the booking/clerk smoke specs, just
# sourced from a timestamp instead of a hashid. Rather than loosen matching
# to method+uri for the whole cassette (which would stop catching genuine
# regressions anywhere else in the body, including the tool call args), match
# on body too, with only the iso8601-with-offset timestamp normalized out
# (wherever it appears — the CSV footer's `recorded_at <iso8601>` is plain
# text, not a JSON-quoted key, since Tools::Analyze returns CSV, not JSON).
normalize_timestamps     = ->(body) { body.to_s.gsub(/\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}/, "TIMESTAMP") }
body_ignoring_timestamps = lambda do |r1, r2|
  normalize_timestamps.call(r1.body) == normalize_timestamps.call(r2.body)
end

RSpec.describe "ReAct AnalyticsAgent smoke",
  :mistral,
  vcr: {match_requests_on: [:method, :uri, body_ignoring_timestamps]} do
  let(:account) { create(:account) }

  it "answers a scoped revenue question using the analyze tool" do
    create(:commerce_order)
    chat     = ReAct.spawn(ReAct::AnalyticsAgent, goal: "What's total revenue this week?", account:)
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(envelope[:message]).to be_present
  end
end
