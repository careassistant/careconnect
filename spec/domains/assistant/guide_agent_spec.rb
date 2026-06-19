# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::GuideAgent, :mistral do
  let(:chat) { create(:assistant_chat) }

  it "answers a domain-concept question from the knowledge doc",
    vcr: {
      cassette_name: "assistant/guide_agent/customer_types",
      match_requests_on: %i[method uri]
    } do
    skip "requires live Mistral API to record cassette"
    guide = described_class.create_agent!(parent: chat)
    reply = guide.ask("what are the types of customer?")

    expect(reply.content).to match(/walk-?in/i)
    expect(reply.content).to match(/regular/i)
  end

  it "embeds the platform knowledge in its instructions" do
    expect(described_class.instructions.call).to include(Assistant::PlatformKnowledge::CONTENT)
  end
end
