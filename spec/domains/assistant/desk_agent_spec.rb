# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::DeskAgent, :deepseek do
  let(:chat) { create(:assistant_chat) }

  it "answers a domain-concept question from the knowledge doc",
    vcr: {
      cassette_name: "assistant/desk_agent/customer_types",
      match_requests_on: %i[method uri]
    } do
    guide = described_class.create_agent!(parent: chat)
    reply = guide.ask("what are the types of customer?")

    expect(reply.content["message"]).to match(/walk-?in/i)
    expect(reply.content["message"]).to match(/regular/i)
  end

  it "embeds the platform knowledge in its instructions" do
    expect(described_class.instructions.call).to include(Assistant::PlatformKnowledge::CONTENT)
  end

  it "exposes the read-only tool set" do
    expect(described_class.tools.call).to match_array(Assistant::ToolRegistry.read_tools)
  end

  it "includes the four report tools among its tools" do
    expect(described_class.tools.call).to include(
      Assistant::Tools::ListQueue,
      Assistant::Tools::CountWalkInsToday,
      Assistant::Tools::CountNewCustomersToday,
      Assistant::Tools::OrdersSummaryToday
    )
  end

  it "answers a live lookup by calling a read tool",
    vcr: {
      cassette_name: "assistant/desk_agent/lookup_provider_free",
      match_requests_on: %i[method uri]
    } do
    create(:provider_profile, name: "Alice Cruz")
    guide = described_class.create_agent!(parent: chat)

    reply = guide.ask("is Alice free?")

    expect(reply.content["message"]).to match(/alice/i)
  end

  it "answers a scoped stat with a single tool",
    vcr: {
      cassette_name: "assistant/desk_agent/scoped_walk_ins",
      match_requests_on: %i[method uri]
    } do
    guide = described_class.create_agent!(parent: chat)

    reply = guide.ask("how many walk-ins today?")

    expect(reply.content["message"]).to match(/walk-?in/i)
  end

  it "composes a full report from the read tools",
    vcr: {
      cassette_name: "assistant/desk_agent/full_report",
      match_requests_on: %i[method uri]
    } do
    guide = described_class.create_agent!(parent: chat)

    reply = guide.ask("how's today going?")

    expect(reply.content["message"]).to match(/queue/i)
    expect(reply.content["message"]).to match(/revenue/i)
  end

  it "renders revenue with the organization currency symbol in a full report",
    pending("needs cassette recording with live Mistral key")

  describe ".resolve_for" do
    it "creates a child chat under the given parent when none is open" do
      desk = described_class.resolve_for(chat)

      expect(desk.agent).to eq(described_class.name)
      expect(desk.parent).to eq(chat)
      expect(desk.status_open?).to be true
    end

    it "reuses the open child on a second call" do
      first = described_class.resolve_for(chat)
      first.messages.create!(role: :assistant, content: "answer")

      expect(described_class.resolve_for(chat)).to eq(first)
    end

    it "closes and replaces a child idle for over an hour" do
      stale = described_class.create_agent!(parent: chat)
      travel_to(2.hours.ago) { stale.messages.create!(role: :assistant, content: "old answer") }

      fresh = described_class.resolve_for(chat)

      expect(stale.reload.status_closed?).to be true
      expect(fresh.id).not_to eq(stale.id)
      expect(fresh.status_open?).to be true
    end
  end

  describe ".attach_charts!" do
    let(:desk) { described_class.create_agent!(parent: chat) }

    def record_analyze_call(desk, arguments)
      msg = desk.messages.create!(role: :assistant)
      msg.tool_calls.create!(
        tool_call_id: SecureRandom.uuid,
        name: Assistant::ChartDeriver::ANALYZE_TOOL_NAME,
        arguments: arguments
      )
    end

    it "attaches server-computed charts from the analyze calls made after since_id" do
      create(:commerce_order)               # draft
      create(:commerce_order, :completed)
      baseline = desk.messages.maximum(:id).to_i

      record_analyze_call(desk, "model" => "orders", "metric" => "count", "group_by" => "status")
      response = {"status" => "done", "message" => "Here's the breakdown.", "chart_hint" => {"type" => "line"}}

      result = described_class.attach_charts!(response, desk: desk, since_id: baseline)

      expect(result).not_to have_key("chart_hint")
      charts = result["charts"]
      expect(charts.size).to eq(1)
      # ChartBuilder's chart hash uses symbol keys (only stringified once the
      # envelope is JSON-serialized) — unlike the row hashes, which are
      # already string-keyed ("x", the metric label) from assign_cell.
      expect(charts.first[:type]).to eq("line")
      buckets = charts.first.fetch(:rows).to_h { |r| [r["x"], r["Count"]] }
      expect(buckets["draft"]).to eq(1)
      expect(buckets["completed"]).to eq(1)
    end

    it "leaves no charts key when nothing chartable ran" do
      baseline = desk.messages.maximum(:id).to_i
      response = {"status" => "done", "message" => "Just an answer."}

      result = described_class.attach_charts!(response, desk: desk, since_id: baseline)

      expect(result).not_to have_key("charts")
    end

    it "ignores analyze calls that predate since_id" do
      record_analyze_call(desk, "model" => "orders", "metric" => "count", "group_by" => "status")
      baseline = desk.messages.maximum(:id).to_i
      response = {"status" => "done", "message" => "Just an answer."}

      result = described_class.attach_charts!(response, desk: desk, since_id: baseline)

      expect(result).not_to have_key("charts")
    end

    it "swallows a ChartBuilder failure and drops charts instead of raising" do
      baseline = desk.messages.maximum(:id).to_i
      record_analyze_call(desk, "model" => "orders", "metric" => "count", "group_by" => "status")
      allow(Assistant::ChartBuilder).to receive(:call).and_raise(StandardError, "boom")
      response = {"status" => "done", "message" => "Here's the breakdown.", "charts" => ["stale"]}

      result = described_class.attach_charts!(response, desk: desk, since_id: baseline)

      expect(result).not_to have_key("charts")
    end

    it "returns non-Hash input unchanged" do
      expect(described_class.attach_charts!("not a hash", desk: desk, since_id: 0)).to eq("not a hash")
    end
  end

  describe "prompt content" do
    subject(:prompt) { described_class.instructions.call }

    it "uses hyphen-free entity code examples for non-catalog entities" do
      expect(prompt).to include("P9N1Q")
      expect(prompt).not_to include("P-ABC")
    end

    it "tells the model to treat recorded_at as the current time" do
      expect(prompt).to match(/recorded_at.*current time/m)
    end

    it "instructs honesty when a metric is missing" do
      expect(prompt).to match(/unavailable/i)
      expect(prompt).to match(/[Nn]ever invent a number/)
    end

    it "renders the tool's formatted revenue rather than a hardcoded dollar sign" do
      expect(prompt).to include("{revenue from orders_summary_today}")
      expect(prompt).not_to include("$X.XX")
    end
  end

  describe "analytics instructions" do
    subject(:prompt) { described_class.instructions.call }

    it "documents the analyze tool" do
      expect(prompt).to match(/analyze/)
      expect(prompt).to match(/analytics/i)
    end

    it "keeps the canonical daily report on the fixed tools" do
      expect(prompt).to include("orders_summary_today")
    end

    it "tells the model never to compute or invent numbers" do
      expect(prompt).to match(/never (compute|invent)/i)
    end
  end

  it "exposes the analyze tool in its tool set" do
    expect(described_class.tools.call).to include(Assistant::Tools::Analyze)
  end

  it "answers a ranged revenue question via analyze",
    vcr: {
      cassette_name: "assistant/desk_agent/analytics_revenue_this_week",
      match_requests_on: %i[method uri]
    } do
    create(:commerce_order, :completed).update_columns(total_cents: 250_00)
    guide = described_class.create_agent!(parent: chat)
    reply = guide.ask("what's our revenue this week?")
    expect(reply.content["message"]).to match(/revenue/i)
  end

  it "ranks top services by revenue via analyze",
    vcr: {
      cassette_name: "assistant/desk_agent/analytics_top_services",
      match_requests_on: %i[method uri]
    } do
    service = create(:catalog_service, name: "Haircut")
    order   = create(:commerce_order)
    order.line_items.create!(
      kind: :service,
      description: "Haircut",
      catalog_item: service,
      amount_type: :fixed,
      unit_price: Money.new(200_00),
      unit_qty: 1
    )
    order.update_columns(status: "completed")
    guide   = described_class.create_agent!(parent: chat)
    reply   = guide.ask("top services by revenue this month")
    expect(reply.content["message"]).to match(/haircut/i)
  end
end
