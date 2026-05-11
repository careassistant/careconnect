# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Agents::CreateCustomerAgent do
  before do
    allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_fields)
      .and_return(full_name: "Juan Dela Cruz", contact_number: "+639171234567")
  end

  describe "#advance — :resolving → :confirming" do
    it "extracts and asks for confirmation" do
      result = described_class.new.advance("create a customer Juan Dela Cruz, phone +639171234567")
      expect(result[:reply]).to include("Juan Dela Cruz")
      expect(result[:reply]).to match(/reply yes/i)
      expect(result[:agent_state][:state]).to eq(:confirming)
    end
  end

  describe "#advance — :confirming with yes" do
    it "returns the create_customer action with the collected attrs" do
      state = { state: :confirming, collected: { full_name: "Juan Dela Cruz", contact_number: "+639171234567" } }
      result = described_class.new(state).advance("yes")
      expect(result[:action]).to eq(:create_customer)
      expect(result[:params]).to include(name: "Juan Dela Cruz")
      expect(result[:done]).to be true
    end
  end

  describe "#advance — :confirming with no" do
    it "returns to :resolving" do
      state = { state: :confirming, collected: {} }
      result = described_class.new(state).advance("no")
      expect(result[:agent_state][:state]).to eq(:resolving)
    end
  end

  describe "#advance — :confirming with ambiguous input" do
    it "stays in :confirming and re-prompts" do
      state = { state: :confirming, collected: {} }
      result = described_class.new(state).advance("uhh")
      expect(result[:agent_state][:state]).to eq(:confirming)
      expect(result[:reply]).to match(/yes or no/i)
    end
  end

  describe "#advance — :resolving with missing full_name" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_fields)
        .and_return({})
    end

    it "raises NeedsClarification asking for a name" do
      expect {
        described_class.new.advance("create a customer")
      }.to raise_error(Assistant::NeedsClarification, /name/i)
    end
  end
end
