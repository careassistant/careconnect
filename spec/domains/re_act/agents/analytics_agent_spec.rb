# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::AnalyticsAgent do
  it "answers .config with the expected name, model, tools, elicitation, and policy" do
    config = described_class.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("analytics")
    expect(config.model).to eq("mistral-large-latest")
    expect(config.tools.map(&:name)).to contain_exactly("analyze", "query")
    expect(config.elicitation_prompt).to eq(ReAct::Elicitation::ZERO_BUDGET)
    expect(config.policy.max_steps).to eq(6)
  end

  it "is registered in the Agent Registry" do
    expect(ReAct::Agents::Registry.resolve("analytics")).to eq(described_class)
  end
end
