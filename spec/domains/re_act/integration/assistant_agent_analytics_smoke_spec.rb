# frozen_string_literal: true

require "rails_helper"

# Analytics delegation through the root (root -> analytics -> analyze):
# single metrics, follow-up comparisons, and the multi-bucket status report.
#
# Part of the "ReAct AssistantAgent smoke" family — the shared top-level
# describe string keeps cassette paths stable across the file split; both
# recording and replay run under the frozen ReActSmoke::RECORDED_AT clock
# (spec/support/re_act_smoke.rb). Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/assistant_agent_analytics_smoke_spec.rb
RSpec.describe "ReAct AssistantAgent smoke", :mistral, :vcr do
  include_context "ReAct smoke clock"

  let(:account) { create(:account) }

  # Analytics delegation (root -> analytics, spec §7's specialist routing) over one
  # multi-turn chat: a revenue question, then a same-chat follow-up comparison.
  # AnalyticsAgent's analyze tool result is JSON (RubyLLMToolAdapter#success_halt
  # serializes the Success payload via to_json) and always carries a `groups` array
  # (Assistant::Analytics::Query#run_aggregate/#finalize) — this proves that array
  # survives the full delegation round-trip as parseable {key,value,magnitude} data,
  # the raw material a host-side chart would render, not just prose in the envelope.
  context "with a revenue report followed by a week-over-week comparison" do
    before do
      create(:commerce_order, :completed, :with_service_item, created_at: Time.current.all_week.begin + 1.day)
      create(:commerce_order, :completed, :with_service_item, created_at: Time.current)
      create(:commerce_order, :completed, :with_service_item, created_at: 1.week.ago.all_week.begin + 1.day)
      create(:commerce_order, :completed, :with_service_item, created_at: 1.week.ago.all_week.begin + 2.days)
    end

    it "answers a revenue question and a follow-up comparison with chart-testable groups data",
      vcr: {match_requests_on: %i[method uri]} do
      chat  = ReAct.spawn(ReAct::AssistantAgent, goal: "What's the revenue this week?", account:)
      first = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(first[:status]).to eq(:completed)

      first_groups = chart_groups(chat)
      expect(first_groups).not_to be_empty
      expect(first_groups).to all(include("key", "value", "magnitude"))
      expect(first_groups.map { |group| group["magnitude"] }).to all(be_a(Numeric))

      second = ReAct.run(chat:, run_at: Time.current.to_f, message: "Compare that to last week.")
      expect(second[:status]).to eq(:completed)

      all_groups = chart_groups(chat)
      expect(all_groups.size).to be > first_groups.size
    end

    # Regression coverage for a harder phrasing: "past week" has no matching
    # preset (Assistant::Analytics::Spec::PRESETS only has calendar-week
    # presets, not a rolling "the week before last_7_days"), and the natural
    # follow-up asks the model to derive an explicit comparison range itself.
    # On mistral-small-latest this used to spiral — the model invented invalid
    # placeholder date_range values (e.g. {"from":"previous_week_start",...})
    # instead of computing literal ISO dates from recorded_at, exhausting
    # max_steps and failing. mistral-large-latest resolves it in one pass with
    # correct literal {from,to} dates, which is why AnalyticsAgent is pinned to
    # it — this test guards that behavior against a future model downgrade.
    it "resolves an ambiguous 'past week' vs 'last week' comparison without a matching preset",
      vcr: {match_requests_on: %i[method uri]} do
      chat  = ReAct.spawn(ReAct::AssistantAgent, goal: "What's the revenue for the past week?", account:)
      first = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(first[:status]).to eq(:completed)

      second = ReAct.run(chat:, run_at: Time.current.to_f, message: "Compare from last week.")
      expect(second[:status]).to eq(:completed)
    end

    # Sub-chat aware (chat.tree spans root + the analytics delegation's child chat) —
    # the analyze tool call happens two levels down from the root chat, same as
    # tool_observations in the lifecycle smoke spec, but also parses each JSON tool
    # message and flattens every `groups` entry found (a chat may include tool calls
    # from other sub-agents too, e.g. clerk resolving a name — those simply have no
    # `groups` key and contribute nothing).
    def chart_groups(chat)
      ReAct::Message.where(assistant_chat_id: chat.tree.map(&:id), role: "tool").order(:id).flat_map do |message|
        JSON.parse(message.content)["groups"] || []
      rescue JSON::ParserError
        []
      end
    end
  end

  # Multi-bucket status report (root -> analytics -> analyze, chained across
  # several models/filters in one turn). v3 composes this from 3 dedicated
  # report tools (count_walk_ins_today/count_new_customers_today/
  # orders_summary_today) plus list_queue; ReAct's AnalyticsAgent has to
  # compose the same answer from its single generalized analyze tool across
  # multiple calls — this proves the model reliably does so for a broad,
  # multi-part request rather than just single-metric queries.
  context "with a full status report spanning queue, walk-ins, new customers, and orders" do
    let!(:waiting_customer) { create(:customer_record, name: "Carl Queue") }
    let!(:walk_in_customer) { create(:customer_record, name: "John WalkIn") }
    let!(:new_customer_today) { create(:customer_record, name: "Fresh Today") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:queued) do
      event = Calendar::Event.new(customer: waiting_customer, owner: Organization.current, starts_at: 20.minutes.ago)
      event.queue_with_details(title: Customer.t(:appointment, name: waiting_customer.full_name))
      event.save!(context: :queue)
      event
    end
    let!(:in_session) do
      Calendar::Event.enqueue_and_start!(
        customer: walk_in_customer, provider: alice, title: Customer.t(:appointment, name: walk_in_customer.full_name)
      )
    end
    let!(:todays_order) { create(:commerce_order, :completed, :with_service_item, created_at: Time.current) }

    it "answers a full report covering waiting, walk-ins, new customers, and orders",
      vcr: {match_requests_on: %i[method uri]} do
      chat     = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Give me today's report: how many customers are waiting, how many walk-ins, " \
              "how many new customers, and today's orders.",
        account:
      )
      envelope = ReAct.run(chat:, run_at: Time.current.to_f)

      expect(envelope[:status]).to eq(:completed)
      expect(envelope[:message]).to match(/Carl|waiting|queue/i)
      expect(envelope[:message]).to match(/walk[\s-]?in|John|session/i)
      expect(envelope[:message]).to match(/Fresh|new customer/i)
      expect(envelope[:message]).to match(/order|revenue/i)
    end
  end
end
