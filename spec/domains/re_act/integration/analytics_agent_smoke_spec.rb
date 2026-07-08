# frozen_string_literal: true

require "rails_helper"

# Live smoke test; recorded once, replayed offline. Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/analytics_agent_smoke_spec.rb
#
# Tools::Analyze's result includes `recorded_at` (Assistant::Analytics::Query
# stamps it with Time.current.iso8601 on every call). That result is echoed
# back as a tool message in the *next* outgoing request body, so the second
# request's body carries a live timestamp that never matches what was
# recorded — the same "id-derived volatile field in the body" problem as the
# booking/clerk smoke specs, just sourced from a timestamp instead of a
# hashid. Rather than loosen matching to method+uri for the whole cassette
# (which would stop catching genuine regressions anywhere else in the body,
# including the tool call args), match on body too, with only `recorded_at`'s
# value normalized out. The value is JSON-nested inside the tool message's
# `content` string, so its quotes are backslash-escaped in the raw body
# (`\"recorded_at\":\"...\"`) — hence the doubled backslashes below.
normalize_recorded_at     = ->(body) { body.to_s.gsub(/\\"recorded_at\\":\\"[^"\\]*\\"/, "RECORDED_AT_NORMALIZED") }
body_ignoring_recorded_at = lambda do |r1, r2|
  normalize_recorded_at.call(r1.body) == normalize_recorded_at.call(r2.body)
end

RSpec.describe "ReAct AnalyticsAgent smoke",
  :mistral,
  vcr: {match_requests_on: [:method, :uri, body_ignoring_recorded_at]} do
  let(:account) { create(:account) }

  it "answers a scoped revenue question using the analyze tool" do
    create(:commerce_order)
    chat     = ReAct.spawn(ReAct::AnalyticsAgent, goal: "What's total revenue this week?", account:)
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(envelope[:message]).to be_present
  end
end
