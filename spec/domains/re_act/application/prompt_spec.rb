# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::Prompt do
  let(:echo_tool) do
    Class.new(ReAct::Domain::Ports::Tool) do
      def name = "echo"
      def description = "Echoes its input back."
      def schema = {}
    end.new
  end

  def config(**overrides)
    ReAct::Domain::AgentConfig.new(
      name: "tester",
      description: "d",
      model: "m",
      role_prompt: "You are a test agent.",
      elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
      **overrides
    )
  end

  it "assembles the five slots in spec §9.1 order" do
    prompt    = described_class.system_for(config, [echo_tool])
    role      = prompt.index("ROLE")
    reasoning = prompt.index("REASONING")
    tools     = prompt.index("TOOLS")
    elicit    = prompt.index("ELICITATION POLICY")
    output    = prompt.index("OUTPUT")
    expect([role, reasoning, tools, elicit, output]).to eq([role, reasoning, tools, elicit, output].sort)
    expect(role).not_to be_nil
  end

  it "renders each tool as name: description" do
    expect(described_class.system_for(config, [echo_tool]))
      .to include("- echo: Echoes its input back.")
  end

  it "says so when there are no tools" do
    expect(described_class.system_for(config, []))
      .to include("You have no tools")
  end

  it "includes the elicitation prompt verbatim" do
    expect(described_class.system_for(config, []))
      .to include(ReAct::Elicitation::ZERO_BUDGET.strip)
  end

  it "appends the schema note, including the message-field convention, only when an output schema is declared" do
    with_schema = described_class.system_for(config(output_schema: Object), [])
    expect(with_schema).to include("output schema")
    expect(with_schema).to include("`message` field")
    expect(described_class.system_for(config, [])).not_to include("output schema")
  end
end
