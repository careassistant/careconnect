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
  # AnalyticsAgent's analyze tool result is plain CSV (RubyLLMToolAdapter#success_halt
  # passes a String payload through unencoded, not to_json'd) — this proves the tool
  # actually executes for real on each turn of the full delegation round-trip, not
  # just that the envelope contains prose. Also verifies the 2026-07-11 chart design:
  # the follow-up "Compare that to last week" must reissue BOTH the original and the
  # new date_range as analyze calls sharing model/metric/group_by in this SAME turn
  # (ChartDeriver.call only sees one delegation-chat trajectory per turn — see
  # AnalyticsAgent's "Charts (automatic)" prompt section) — and the root's own final
  # text must never leak the trailing chart_hint JSON AgentTool#marshal appends to the
  # analytics tool's observation (design doc §6).
  context "with a revenue report followed by a week-over-week comparison" do
    before do
      create(:commerce_order, :completed, :with_service_item, created_at: Time.current.all_week.begin + 1.day)
      create(:commerce_order, :completed, :with_service_item, created_at: Time.current)
      create(:commerce_order, :completed, :with_service_item, created_at: 1.week.ago.all_week.begin + 1.day)
      create(:commerce_order, :completed, :with_service_item, created_at: 1.week.ago.all_week.begin + 2.days)
    end

    it "answers a revenue question and a follow-up comparison, reissuing both date " \
       "ranges as matching analyze calls for the chart, without leaking chart_hint JSON",
      vcr: {match_requests_on: %i[method uri]} do
      chat  = ReAct.spawn(ReAct::AssistantAgent, goal: "What's the revenue this week?", account:)
      first = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(first[:status]).to eq(:completed)

      first_rows = analyze_tool_rows(chat)
      expect(first_rows).not_to be_empty

      second = ReAct.run(chat:, run_at: Time.current.to_f, message: "Compare that to last week.")
      expect(second[:status]).to eq(:completed)

      all_rows = analyze_tool_rows(chat)
      expect(all_rows.size).to be > first_rows.size

      # Scope to the analytics chat's OWN current-turn trajectory (its last user
      # message forward — the redelegation's own turn boundary, set by
      # AgentTool#reuse) via the exact mechanism ChatJob#charts_for uses, so this
      # only sees the SECOND delegation's analyze calls, not the first turn's
      # (which may have had no group_by at all — a plain scalar answer).
      # Chat#agent stores the fully-qualified class name (constantize-able on
      # resume), not the short registered agent_name ("analytics") — confirmed
      # against live Chat rows during this task's own live-recording run.
      analytics_chat  = chat.sub_chats.find_by(agent: ReAct::AnalyticsAgent.name)
      trajectory      = ReAct::Container[:projection].from(analytics_chat)
      analyze_actions = trajectory.steps.select { |s| s.is_a?(ReAct::Domain::Steps::Action) && s.tool_name == "analyze" }
      group_bys       = analyze_actions.map { |a| a.arguments["group_by"] }.uniq
      date_ranges     = analyze_actions.filter_map { |a| a.arguments["date_range"] }
      expect(group_bys).to eq(["day"]) # every call in the comparison turn groups by day
      expect(date_ranges.uniq.size).to be >= 2 # at least this-week and last-week both present

      expect(second[:message]).not_to match(/chart_hint/i)
      expect(second[:message]).not_to include('"type"')
    end

    # Regression coverage for a harder phrasing: "past week" has no matching
    # preset (Tools::Analyze::Spec::PRESETS only has calendar-week presets,
    # not a rolling "the week before last_7_days"), and the natural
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
    # tool_observations in the lifecycle smoke spec. Scoped to `analyze` tool
    # observations specifically (via the message's parent tool call) since a chat may
    # include tool calls from other sub-agents too, e.g. clerk resolving a name — CSV
    # has no `groups` marker to filter on the way the old JSON payload did. Returns
    # every non-comment, non-header data line (the CSV rows a host-side chart would
    # eventually consume).
    def analyze_tool_rows(chat)
      ReAct::Message
        .joins(:parent_tool_call)
        .where(assistant_chat_id: chat.tree.map(&:id), role: "tool", assistant_tool_calls: {name: "analyze"})
        .order(:id)
        .flat_map { |message| message.content.lines.reject { |line| line.start_with?("#") || line.strip.empty? }.drop(1) }
    end
  end

  # Guards the "chart it" root-routing gap (2026-07-11): a bare follow-up carrying no
  # metric/range of its own must still be recognized as an analytics request and
  # re-delegated with the earlier context restated, not answered directly by the root
  # (which has no analyze tool and cannot render charts itself) — a self-answered
  # "chart it" never produces the analytics delegation ChatJob#charts_for requires to
  # attach a chart at all. See docs/superpowers/specs/2026-07-11-react-analytics-agent-charts-design.md.
  context "with a revenue report followed by a bare 'chart it' follow-up" do
    before do
      create(:commerce_order, :completed, :with_service_item, created_at: Time.current.all_week.begin + 1.day)
      create(:commerce_order, :completed, :with_service_item, created_at: Time.current)
    end

    it "re-delegates a bare 'chart it' to analytics with a group_by, instead of answering directly",
      vcr: {match_requests_on: %i[method uri]} do
      chat  = ReAct.spawn(ReAct::AssistantAgent, goal: "What's the revenue this week?", account:)
      first = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(first[:status]).to eq(:completed)

      second = ReAct.run(chat:, run_at: Time.current.to_f, message: "Chart it.")
      expect(second[:status]).to eq(:completed)
      expect(second[:message]).not_to match(/can't|cannot|don't have the ability|no ability/i)

      analytics_chat  = chat.sub_chats.find_by(agent: ReAct::AnalyticsAgent.name)
      trajectory      = ReAct::Container[:projection].from(analytics_chat)
      analyze_actions = trajectory.steps.select { |s| s.is_a?(ReAct::Domain::Steps::Action) && s.tool_name == "analyze" }
      call_args       = analyze_actions.map(&:arguments)

      # The requested breakdown must be present — the whole point of "chart it".
      expect(call_args.map { |a| a["group_by"] }).to include("day")
      # A bare scalar re-answer alongside it is harmless (ChartDeriver ignores calls
      # with no group_by), but an exact-duplicate call is a real defect: ChartDeriver
      # merges same-[model,metric,group_by] calls into one comparison chart, so two
      # identical calls would render a bogus two-series chart with duplicate series.
      expect(call_args.uniq.size).to eq(call_args.size)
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
