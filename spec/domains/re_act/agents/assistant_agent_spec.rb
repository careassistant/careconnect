# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::AssistantAgent do
  it "answers .config with the expected name, model, and policy" do
    config = described_class.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("assistant")
    expect(config.model).to eq("deepseek-v4-pro")
    expect(config.provider).to eq(:deepseek)
    expect(config.assume_model_exists).to be(true)
    expect(config.policy.max_steps).to eq(8)
    expect(config.policy.ask_budget).to eq(2)
  end

  it "carries ask_user, a resolution-scoped query, and one delegation tool per sub-agent" do
    tools = described_class.config.tools
    expect(tools.map(&:name)).to contain_exactly(
      "ask_user", "query", "booking", "session", "clerk", "analytics"
    )
  end

  # The capability boundary (design 2026-07-11-root-query-resolution): the
  # root's customers view carries NO contact columns, so a staff lookup
  # question is structurally unanswerable here and must route to clerk.
  it "scopes its query tool to resolution-only column views" do
    query = described_class.config.tools.find { |t| t.name == "query" }
    views = query.models.to_h { |m| [m.key, m.columns] }
    expect(views).to eq(
      "customers" => %w[code full_name],
      "providers" => %w[code full_name availability next_free_at]
    )
  end

  it "wires each sub_agent with its slot-3 description" do
    delegations = described_class.config.tools.select { |t| t.is_a?(ReAct::Infrastructure::Tools::AgentTool) }
    expect(delegations.map(&:description)).to all(be_present)
    expect(described_class.sub_agent_refs).to eq(%w[booking session clerk analytics])
  end

  it "has a real, non-zero-budget elicitation prompt" do
    expect(described_class.config.elicitation_prompt).not_to eq(ReAct::Elicitation::ZERO_BUDGET)
    expect(described_class.config.elicitation_prompt.downcase).to match(/budget/)
  end

  # Drift guards: the role prompt's routing bullets hand-duplicate what the
  # sub_agent declarations register, and the elicitation prompt states the
  # ask budget — d7aa9588 fixed exactly this class of drift once already.
  it "names every registered sub-agent in its role prompt" do
    described_class.sub_agent_refs.each do |name|
      expect(described_class.config.role_prompt).to include(name),
        "role prompt no longer mentions sub-agent '#{name}' — routing bullets have drifted"
    end
  end

  it "states the enforced ask budget verbatim in its elicitation prompt" do
    expect(described_class.config.elicitation_prompt)
      .to include("at most #{described_class.config.policy.ask_budget} questions per run")
  end

  it "is registered in the Agent Registry" do
    expect(ReAct::Agents::Registry.resolve("assistant")).to eq(described_class)
  end

  it "passes the registry's elicitation contract lint alongside its sub-agents" do
    expect { ReAct::Agents::Registry.lint! }.not_to raise_error
  end
end
