# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Agents::Base do
  include Dry::Monads[:result]

  # rubocop:disable Style/MultilineBlockChain -- anonymous class needs its own
  # def self.name body before .tap can class_eval the DSL onto it
  def define_agent(_name, &body)
    Class.new(described_class) do
      def self.name = "ReActTemp::#{object_id}"
    end.tap { |klass| klass.class_eval(&body) }
  end
  # rubocop:enable Style/MultilineBlockChain

  after do
    ReAct::Agents::Registry.unregister("dsl_test")
    ReAct::Agents::Registry.unregister("dsl_orchestrator")
  end

  it "builds an AgentConfig from the DSL and registers itself on agent_name" do
    klass = define_agent("dsl_test") do
      agent_name "dsl_test"
      description "a DSL-defined test agent"
      model "mistral-small-latest"
      role "You are a test agent."
      elicitation ReAct::Elicitation::ZERO_BUDGET
      tool ReActDemo::LookupTool.new
      policy max_steps: 4
    end

    config = klass.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("dsl_test")
    expect(config.description).to eq("a DSL-defined test agent")
    expect(config.model).to eq("mistral-small-latest")
    expect(config.role_prompt).to eq("You are a test agent.")
    expect(config.elicitation_prompt).to eq(ReAct::Elicitation::ZERO_BUDGET)
    expect(config.tools.sole).to be_a(ReActDemo::LookupTool)
    expect(config.policy.max_steps).to eq(4)
    expect(ReAct::Agents::Registry.resolve("dsl_test")).to eq(klass)
  end

  it "materializes sub_agent refs as AgentTools with slot-3 overrides" do
    klass = define_agent("dsl_orchestrator") do
      agent_name "dsl_orchestrator"
      description "orchestrates"
      model "mistral-small-latest"
      role "You orchestrate."
      elicitation ReAct::Elicitation::ZERO_BUDGET
      sub_agent :demo, description: "Delegates ONE city lookup", confirmable: true
    end

    tool = klass.config.tools.sole
    expect(tool).to be_a(ReAct::Infrastructure::Tools::AgentTool)
    expect(tool.name).to eq("demo")
    expect(tool.description).to eq("Delegates ONE city lookup")
    expect(tool.confirmable?).to be(true)
    expect(klass.sub_agent_refs).to eq(%w[demo])
  end

  describe ".find_chat" do
    it "returns the agent's latest engaged root chat for the account via the facade" do
      account = create(:account)
      chat    = ReAct.spawn(ReActDemo::DemoAgent, goal: "g", account:)

      expect(ReActDemo::DemoAgent.find_chat(account:)).to eq(chat)
    end

    it "returns nil when the account has no engaged chat for the agent" do
      expect(ReActDemo::DemoAgent.find_chat(account: create(:account))).to be_nil
    end
  end

  it "raises through AgentConfig when required DSL fields are missing" do
    klass = define_agent("dsl_test") do
      agent_name "dsl_test"
      model "mistral-small-latest"
      # description / role / elicitation missing
    end
    expect { klass.config }.to raise_error(Dry::Struct::Error)
  end
end
