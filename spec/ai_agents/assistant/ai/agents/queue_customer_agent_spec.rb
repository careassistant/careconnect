# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Agents::QueueCustomerAgent do
  let!(:provider) { create(:provider_profile, name: "John Santos") }
  let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }

  describe "#advance — :resolving → :confirming (happy path)" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_queue_fields)
        .and_return(customer_name: "Juan", provider_name: "John")
    end

    it "resolves and asks for confirmation" do
      result = described_class.new.advance("queue Juan with John")
      expect(result[:reply]).to include("Juan Dela Cruz", "John Santos")
      expect(result[:agent_state][:state]).to eq(:confirming)
    end
  end

  describe "#advance — :confirming with yes" do
    let(:state) do
      {
        state:     :confirming,
        collected: { customer_name: "Juan", provider_name: "John" },
        customer:  { id: customer.id, code: customer.code, full_name: customer.full_name },
        provider:  { id: provider.id, full_name: provider.full_name }
      }
    end

    it "returns the enqueue_customer action with model objects" do
      result = described_class.new(state).advance("yes")
      expect(result[:action]).to eq(:enqueue_customer)
      expect(result[:params][:customer]).to eq(customer)
      expect(result[:params][:provider]).to eq(provider)
      expect(result[:done]).to be true
    end
  end

  describe "#advance — :confirming with no" do
    it "returns to :resolving" do
      state = { state: :confirming, collected: {}, customer: nil, provider: nil }
      result = described_class.new(state).advance("no")
      expect(result[:agent_state][:state]).to eq(:resolving)
    end
  end

  describe "#advance — ambiguous customer" do
    before do
      create(:customer_record, name: "Juan Reyes")
      allow(Assistant::AI::FieldExtractor).to receive(:extract_queue_fields)
        .and_return(customer_name: "Juan", provider_name: "John")
    end

    it "raises NeedsClarification" do
      expect {
        described_class.new.advance("queue Juan with John")
      }.to raise_error(Assistant::NeedsClarification, /which one|multiple/i)
    end
  end

  describe "#advance — missing provider" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_queue_fields)
        .and_return(customer_name: "Juan")
    end

    it "raises NeedsClarification asking for a provider" do
      expect {
        described_class.new.advance("queue Juan")
      }.to raise_error(Assistant::NeedsClarification, /provider|staff|which/i)
    end
  end

  describe "#advance — missing customer" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_queue_fields)
        .and_return(provider_name: "John")
    end

    it "raises NeedsClarification asking for a customer" do
      expect {
        described_class.new.advance("queue with John")
      }.to raise_error(Assistant::NeedsClarification, /customer|code|name/i)
    end
  end
end
