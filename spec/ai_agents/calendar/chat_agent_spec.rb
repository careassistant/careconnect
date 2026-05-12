# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::ChatAgent, type: :model do
  describe "instructions" do
    it "includes queue-and-start walk-in procedure trigger phrase" do
      expect(described_class.instructions).to include("Queue [code] and immediately start")
    end

    it "references the Queue ID code format starting with Q" do
      expect(described_class.instructions).to include('starts with "Q"')
    end
  end

  describe "CAPABILITIES" do
    it "is a frozen array of 5 strings" do
      expect(described_class::CAPABILITIES).to be_a(Array)
      expect(described_class::CAPABILITIES.size).to eq(5)
      expect(described_class::CAPABILITIES).to be_frozen
      expect(described_class::CAPABILITIES).to all(be_a(String))
    end
  end
end
