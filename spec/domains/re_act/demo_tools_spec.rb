# frozen_string_literal: true

require "rails_helper"

RSpec.describe "ReActDemo tools" do
  include Dry::Monads[:result]

  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "demo", depth: 0)
  end

  describe ReActDemo::LookupTool do
    let(:tool) { described_class.new }

    it_behaves_like "a ReAct tool port"

    it "returns canned data for a known city" do
      expect(tool.call(context: tool_context, city: "Paris")).to eq(Success("code for Paris is ZX-99"))
    end

    it "returns informative feedback for an unknown city (spec §4.2 corollary)" do
      result = tool.call(context: tool_context, city: "Atlantis")
      expect(result).to eq(Failure[:tool_error, "no rows matched city 'Atlantis'"])
    end

    it "is not confirmable" do
      expect(tool.confirmable?).to be(false)
    end
  end

  describe ReActDemo::ArchiveTool do
    let(:tool) { described_class.new }

    before { described_class.reset! }

    it_behaves_like "a ReAct tool port"

    it "is confirmable" do
      expect(tool.confirmable?).to be(true)
    end

    it "records invocations at class level" do
      tool.call(context: tool_context, city: "Berlin")
      expect(described_class.invocations).to eq([{city: "Berlin"}])
    end
  end

  describe ReActDemo::DemoAgent do
    it "answers .config with a valid AgentConfig (resolver convention)" do
      config = described_class.config
      expect(config).to be_a(ReAct::Domain::AgentConfig)
      expect(config.model).to eq("mistral-small-latest")
      expect(config.tools.map(&:name)).to contain_exactly("lookup", "archive_city")
    end
  end
end
