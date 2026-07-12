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

  it "declares an output_schema with an optional chart_hint field" do
    schema = described_class.config.output_schema
    expect(schema).to eq(ReAct::AnalyticsAgent::OutputSchema)

    # RubyLLM::Schema DSL fields register as CLASS-level state (ruby_llm-schema
    # gem, lib/ruby_llm/schema.rb's `class << self; def properties; def
    # required_properties; end` — verified against the installed gem source, not
    # assumed from naming) — no instantiation needed.
    expect(schema.properties.keys.map(&:to_s)).to include("message", "chart_hint")
    expect(schema.required_properties.map(&:to_s)).to eq(["message"]) # chart_hint stays optional
  end
end
