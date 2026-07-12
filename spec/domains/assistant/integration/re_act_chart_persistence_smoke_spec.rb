# frozen_string_literal: true

require "rails_helper"

# Cross-system boundary check (2026-07-11 chart-persistence fix, see
# app/domains/re_act/jobs/chat_job.rb#persist_charts! and
# app/domains/assistant/models/message.rb#reply_content). ReAct::ChatJob
# computes a turn's chart fresh for the live broadcast only — the page-
# reload/history endpoint (Api::Assistant::MessagesController) reads the
# SAME assistant_messages row back through a DIFFERENT AR class,
# Assistant::Message, which has no idea a chart exists unless ChatJob wrote
# it into content_raw. This proves the whole chain survives that boundary,
# not just the in-memory broadcast payload.
#
# Reuses the cassette already recorded for the identical "revenue this week"
# -> "chart it" conversation in assistant_agent_analytics_smoke_spec.rb — the
# real model interaction is unrelated to which spec reads the resulting row,
# so replaying it here needs no fresh live call.
RSpec.describe "ReAct chart persistence across the Assistant::Message boundary", :mistral, :vcr do
  include_context "ReAct smoke clock"

  let(:account) { create(:account) }

  it "persists a chart derived from a 'chart it' follow-up so Assistant::Message#message_record surfaces it too",
    vcr: {
      cassette_name: "re_act_assistant_agent_smoke/with_a_revenue_report_followed_by_a_bare_chart_it_follow_up/" \
                     "re_delegates_a_bare_chart_it_to_analytics_with_a_group_by_instead_of_answering_directly",
      match_requests_on: %i[method uri]
    } do
    create(:commerce_order, :completed, :with_service_item, created_at: Time.current.all_week.begin + 1.day)
    create(:commerce_order, :completed, :with_service_item, created_at: Time.current)

    # Through ChatJob#perform, not ReAct.run directly — persist_charts! only
    # runs inside ChatJob#final_reply_for, so calling the engine directly (as
    # the ReAct-side smoke specs do) would silently skip the very step this
    # test exists to prove.
    ReAct::ChatJob.new.perform(account.id, {"message" => "What's the revenue this week?"})
    ReAct::ChatJob.new.perform(account.id, {"message" => "Chart it."})

    chat       = ReAct::AssistantAgent.find_chat(account:)
    root_final = chat.messages.by(:assistant).untagged.order(:created_at, :id).last
    expect(root_final.content_raw).to include("charts")
    expect(root_final.content_raw["charts"]).not_to be_empty

    # The actual read path: a different AR class over this SAME row, which
    # is what Api::Assistant::MessagesController#index queries for history.
    history_reply = Assistant::Message.find(root_final.id).message_record["reply"]
    charts        = history_reply.dig("content", "charts")
    expect(charts).not_to be_blank
    expect(charts.first).to include("type", "title")
  end
end
