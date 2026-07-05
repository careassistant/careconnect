# frozen_string_literal: true

require "rails_helper"

RSpec.describe "ReAct::Domain::Steps" do
  describe ReAct::Domain::Steps::Thought do
    it "requires non-blank text" do
      expect { described_class.new(text: "") }.to raise_error(Dry::Struct::Error)
      expect(described_class.new(text: "hm").text).to eq("hm")
    end
  end

  describe ReAct::Domain::Steps::Action do
    it "defaults arguments to a frozen empty hash" do
      action = described_class.new(tool_name: "lookup")
      expect(action.arguments).to eq({})
      expect(action.arguments).to be_frozen
    end

    it "requires a tool name" do
      expect { described_class.new(tool_name: "") }.to raise_error(Dry::Struct::Error)
    end
  end

  describe ReAct::Domain::Steps::Observation do
    it "defaults success to true" do
      expect(described_class.new(content: "ok").success).to be(true)
    end

    it "coerces content to string" do
      expect(described_class.new(content: 42).content).to eq("42")
    end

    it "carries success: false as recoverable-error feedback" do
      expect(described_class.new(content: "no rows", success: false).success).to be(false)
    end
  end

  describe ReAct::Domain::Steps::FinalAnswer do
    it "requires non-blank text" do
      expect { described_class.new(text: "") }.to raise_error(Dry::Struct::Error)
    end
  end
end
