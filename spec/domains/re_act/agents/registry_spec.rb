# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Agents::Registry do
  let(:definition) do
    Class.new do
      def self.name   = "TempAgents::Alpha"
      def self.config = Struct.new(:description).new("does alpha things")
    end
  end

  after { described_class.unregister("alpha") }

  it "registers and resolves a definition by name" do
    described_class.register("alpha", definition)
    expect(described_class.resolve(:alpha)).to eq(definition)
    expect(described_class.names).to include("alpha")
  end

  it "answers description_for from the definition's config" do
    described_class.register("alpha", definition)
    expect(described_class.description_for(:alpha)).to eq("does alpha things")
  end

  it "raises KeyError for an unknown name" do
    expect { described_class.resolve("nope") }.to raise_error(KeyError, /no agent registered/)
  end

  it "raises DuplicateName when a different class takes a registered name" do
    other = Class.new { def self.name = "TempAgents::Beta" }
    described_class.register("alpha", definition)
    expect { described_class.register("alpha", other) }
      .to raise_error(described_class::DuplicateName)
  end

  it "allows the same class name to re-register (code reload)" do
    described_class.register("alpha", definition)
    reloaded = Class.new { def self.name = "TempAgents::Alpha" }
    expect { described_class.register("alpha", reloaded) }.not_to raise_error
    expect(described_class.resolve("alpha")).to eq(reloaded)
  end

  # rubocop:disable Style/MultilineBlockChain -- anonymous class needs its own
  # def self.name body before .tap can apply the DSL calls onto it
  def dsl_agent(name, sub: nil)
    Class.new(ReAct::Agents::Base) do
      def self.name = "ReActTemp::Lint#{object_id}"
    end.tap do |klass|
      klass.agent_name(name)
      klass.description("d")
      klass.model("m")
      klass.role("r")
      klass.elicitation(ReAct::Elicitation::ZERO_BUDGET)
      klass.sub_agent(sub) if sub
    end
  end
  # rubocop:enable Style/MultilineBlockChain

  describe ".lint!" do
    after do
      described_class.unregister("cyclic_a")
      described_class.unregister("cyclic_b")
    end

    it "returns [] when the definition graph is acyclic and all configs construct" do
      expect(described_class.lint!).to eq([])
    end

    it "returns the cycle path when sub_agent references form a loop" do
      dsl_agent("cyclic_a", sub: :cyclic_b)
      dsl_agent("cyclic_b", sub: :cyclic_a)
      expect(described_class.lint!).to eq(%w[cyclic_a cyclic_b cyclic_a])
    end

    it "raises when a registered definition's config cannot construct" do
      broken = Class.new(ReAct::Agents::Base) { def self.name = "ReActTemp::Broken" }
      broken.agent_name("cyclic_a")   # registered but description/role/etc. missing
      expect { described_class.lint! }.to raise_error(Dry::Struct::Error)
    end

    it "raises when a registered tool schema declares the reserved 'context' param" do
      bad_tool = Class.new(ReAct::Domain::Ports::Tool) do
        def name = "bad"
        def description = "d"
        def schema = {context: {type: :string}}
        def call(context:, **) = nil # rubocop:disable Lint/UnusedMethodArgument
      end
      agent    = dsl_agent("cyclic_a")
      agent.tool(bad_tool.new)
      agent.instance_variable_set(:@config, nil) # drop the memo so config rebuilds with the tool

      expect { described_class.lint! }
        .to raise_error(ArgumentError, /reserved param 'context'/)
    end
  end

  describe ".lint! — elicitation contract" do
    after { described_class.unregister("cyclic_a") }

    it "passes a zero-budget prompt lacking any mention of options" do
      dsl_agent("cyclic_a") # dsl_agent already sets ZERO_BUDGET, which has no "option" mention
      expect(described_class.lint!).to eq([])
    end

    it "raises naming the missing elements for a prompt with no assumption or budget language" do
      agent = dsl_agent("cyclic_a")
      agent.elicitation("ELICITATION POLICY\nJust ask whatever you want.")
      agent.instance_variable_set(:@config, nil)

      expect { described_class.lint! }.to raise_error(
        ReAct::Domain::Errors::MissingElicitationContract,
        /cyclic_a.*ask-vs-assume boundary.*stated budget.*options discipline/
      )
    end
  end
end
