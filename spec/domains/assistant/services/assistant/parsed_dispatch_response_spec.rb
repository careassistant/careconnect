# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ParsedDispatchResponse do
  describe ".from_content" do
    it "parses a Hash with string keys" do
      result = described_class.from_content(
        "status" => "done",
        "prompt" => "call queue_customer",
        "confirmation_message" => "",
        "tool_names" => %w[queue_customer start_queued_session]
      )

      expect(result.status).to eq("done")
      expect(result.prompt).to eq("call queue_customer")
      expect(result.tool_names).to eq(%w[queue_customer start_queued_session])
    end

    it "parses a Hash with symbol keys" do
      result = described_class.from_content(
        status: "confirmation",
        confirmation_message: "Carl OK?",
        prompt: "",
        tool_names: []
      )

      expect(result.status).to eq("confirmation")
      expect(result.confirmation_message).to eq("Carl OK?")
      expect(result.tool_names).to eq([])
    end

    it "parses a JSON string" do
      json   = '{"status":"done","prompt":"go","confirmation_message":"","tool_names":["finish_session"]}'
      result = described_class.from_content(json)

      expect(result.status).to eq("done")
      expect(result.tool_names).to eq(["finish_session"])
    end

    it "returns the empty singleton for invalid JSON" do
      result = described_class.from_content("not json{")

      expect(result.status).to be_nil
      expect(result.tool_names).to eq([])
    end

    it "returns the empty singleton for nil" do
      result = described_class.from_content(nil)

      expect(result.status).to be_nil
      expect(result.confirmation_message).to eq("")
      expect(result.prompt).to eq("")
      expect(result.tool_names).to eq([])
    end

    it "coerces missing fields to safe defaults" do
      result = described_class.from_content("status" => "pending")

      expect(result.status).to eq("pending")
      expect(result.confirmation_message).to eq("")
      expect(result.prompt).to eq("")
      expect(result.tool_names).to eq([])
    end

    it "coerces tool_names to an array of strings" do
      result = described_class.from_content("tool_names" => [:queue_customer, "start_queued_session"])

      expect(result.tool_names).to eq(%w[queue_customer start_queued_session])
    end
  end

  describe ".from" do
    it "reads .content off the response object" do
      response = double("response", content: {"status" => "done", "tool_names" => []})

      expect(described_class.from(response).status).to eq("done")
    end

    it "handles a nil response" do
      expect(described_class.from(nil).status).to be_nil
    end
  end

  describe ".empty" do
    it "returns the same frozen singleton on each call" do
      expect(described_class.empty).to be(described_class.empty)
      expect(described_class.empty).to be_frozen
    end

    it "freezes the tool_names array so callers cannot mutate the singleton" do
      expect { described_class.empty.tool_names << "injected" }.to raise_error(FrozenError)
    end
  end
end
