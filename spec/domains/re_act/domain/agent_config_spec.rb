# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::AgentConfig do
  def config(**overrides)
    described_class.new(
      name: "researcher",
      description: "Delegates research",
      model: "mistral-small-latest",
      role_prompt: "You are a researcher.",
      elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
      **overrides
    )
  end

  it "builds with defaults: no tools, default policy, no output schema" do
    expect(config.tools).to eq([])
    expect(config.policy).to eq(ReAct::Domain::Policy.new)
    expect(config.output_schema).to be_nil
  end

  it "raises on a blank elicitation prompt — elicitation is deliberate (spec §9.3)" do
    expect { config(elicitation_prompt: "") }.to raise_error(Dry::Struct::Error)
  end

  it "raises when the elicitation prompt is omitted entirely" do
    expect do
      described_class.new(name: "x", description: "y", model: "z", role_prompt: "r")
    end.to raise_error(Dry::Struct::Error)
  end

  it "provides ZERO_BUDGET as a frozen never-ask policy" do
    expect(ReAct::Elicitation::ZERO_BUDGET).to be_frozen
    expect(ReAct::Elicitation::ZERO_BUDGET).to include("Budget: 0 questions")
  end
end
