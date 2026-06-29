# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::CommandParser do
  describe ".match" do
    it "recognizes a finish command and extracts the session code" do
      result = described_class.match("finish the session for Jane Cruz #Qabc123")

      expect(result.intent).to eq(:finish)
      expect(result.slots).to eq(session_code: "Qabc123")
    end

    it "recognizes a start command and extracts session, service, and provider codes" do
      result = described_class.match("start Jane Cruz #Qabc123 Swedish Massage #SVC-AB1 with Maria Santos #PABC1")

      expect(result.intent).to eq(:start)
      expect(result.slots).to eq(
        session_code: "Qabc123",
        provider_code: "PABC1",
        service_codes: ["SVC-AB1"]
      )
    end

    it "recognizes a queue-new command with a provider and extracts name + provider code" do
      result = described_class.match("queue customer Bob Tan for Maria Santos #PABC1")

      expect(result.intent).to eq(:queue_new)
      expect(result.slots).to eq(full_name: "Bob Tan", provider_code: "PABC1")
    end

    it "recognizes a bare queue-new command (no provider) with just the name" do
      result = described_class.match("queue customer Bob Tan")

      expect(result.intent).to eq(:queue_new_bare)
      expect(result.slots).to eq(full_name: "Bob Tan")
    end

    it "prefers the provider form over the bare form when 'for … #P…' is present" do
      result = described_class.match("queue customer Bob Tan for Maria Santos #PABC1")

      expect(result.intent).to eq(:queue_new)
    end

    it "trims surrounding whitespace before matching" do
      result = described_class.match("  finish the session for Jane #Qabc123  ")

      expect(result.intent).to eq(:finish)
      expect(result.slots).to eq(session_code: "Qabc123")
    end

    it "does not false-match 'start new customer …' (no #Q… code) — falls through" do
      expect(described_class.match("start new customer Bob Tan Massage with Maria #PABC1")).to be_nil
    end

    it "returns nil for free-form text" do
      expect(described_class.match("how's today going?")).to be_nil
    end

    it "returns nil for an empty or blank message" do
      expect(described_class.match("")).to be_nil
      expect(described_class.match("   ")).to be_nil
      expect(described_class.match(nil)).to be_nil
    end
  end
end
