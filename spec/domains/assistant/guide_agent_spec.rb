# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::GuideAgent, :mistral do
  let(:chat) { create(:assistant_chat) }

  it "answers a domain-concept question from the knowledge doc",
    vcr: {
      cassette_name: "assistant/guide_agent/customer_types",
      match_requests_on: %i[method uri]
    } do
    guide = described_class.create_agent!(parent: chat)
    reply = guide.ask("what are the types of customer?")

    expect(reply.content).to match(/walk-?in/i)
    expect(reply.content).to match(/regular/i)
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
      cassette_name: "assistant/guide_agent/lookup_provider_free",
      match_requests_on: %i[method uri]
    } do
    create(:provider_profile, name: "Alice Cruz")
    guide = described_class.create_agent!(parent: chat)

    reply = guide.ask("is Alice free?")

    expect(reply.content).to match(/alice/i)
  end

  it "answers a scoped stat with a single tool",
    vcr: {
      cassette_name: "assistant/guide_agent/scoped_walk_ins",
      match_requests_on: %i[method uri]
    } do
    guide = described_class.create_agent!(parent: chat)

    reply = guide.ask("how many walk-ins today?")

    expect(reply.content).to match(/walk-?in/i)
  end

  it "composes a full report from the read tools",
    vcr: {
      cassette_name: "assistant/guide_agent/full_report",
      match_requests_on: %i[method uri]
    } do
    guide = described_class.create_agent!(parent: chat)

    reply = guide.ask("how's today going?")

    expect(reply.content).to match(/queue/i)
    expect(reply.content).to match(/revenue/i)
  end
end
