# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::ClerkAgent do
  it "answers .config with the expected name, model, tools, elicitation, and policy" do
    config = described_class.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("clerk")
    expect(config.model).to eq("mistral-small-latest")
    expect(config.tools.map(&:name)).to contain_exactly(
      "find_customer",
      "create_customer",
      "update_customer",
      "find_provider",
      "find_service",
      "mark_provider_late",
      "mark_provider_unavailable",
      "query"
    )
    expect(config.elicitation_prompt).to eq(ReAct::Elicitation::ZERO_BUDGET)
    expect(config.policy.max_steps).to eq(6)
  end

  it "grounds its role prompt in Assistant::PlatformKnowledge::CONTENT" do
    expect(described_class.config.role_prompt).to include(Assistant::PlatformKnowledge::CONTENT)
  end

  it "gates update_customer, mark_provider_late, and mark_provider_unavailable, auto-runs the rest" do
    gated = %w[update_customer mark_provider_late mark_provider_unavailable]
    described_class.config.tools.each do |tool|
      expect(tool.confirmable?).to eq(gated.include?(tool.name))
    end
  end

  it "is registered in the Agent Registry" do
    expect(ReAct::Agents::Registry.resolve("clerk")).to eq(described_class)
  end
end
