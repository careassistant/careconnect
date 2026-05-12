# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Agents::WalkInSessionAgent do
  let!(:provider) { create(:provider_profile, name: "John Santos") }
  let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
  let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }

  describe "#advance — :resolving → :confirming (happy path)" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_session_fields)
        .and_return(customer_name: "Juan", service_names: ["haircut"], provider_name: "John")
    end

    it "extracts, resolves, and asks for confirmation" do
      result = described_class.new.advance("start a haircut session for Juan to John")

      expect(result[:reply]).to include("Juan Dela Cruz", "Haircut", "John Santos")
      expect(result[:reply]).to match(/reply yes/i)
      expect(result[:agent_state][:state]).to eq(:confirming)
    end

    it "round-trips state through serialization" do
      result = described_class.new.advance("...")
      restored = described_class.new(result[:agent_state])
      expect(restored.send(:instance_variable_get, :@state)).to eq(:confirming)
    end
  end

  describe "#advance — :confirming with yes" do
    let(:state) do
      {
        state:     :confirming,
        collected: { customer_name: "Juan", service_names: ["haircut"], provider_name: "John" },
        customer:  { id: customer.id, code: customer.code, full_name: customer.full_name, new: false },
        provider:  { id: provider.id, full_name: provider.full_name },
        services:  [{ id: service.id, name: service.name, price: service.price.to_s }]
      }
    end

    it "returns the start_walk_in_session action with model objects" do
      result = described_class.new(state).advance("yes")
      expect(result[:done]).to be true
      expect(result[:action]).to eq(:start_walk_in_session)
      expect(result[:params][:customer]).to eq(customer)
      expect(result[:params][:provider]).to eq(provider)
      expect(result[:params][:services]).to contain_exactly(service)
      expect(result[:summary]).to be_a(String).and(be_present)
    end
  end

  describe "#advance — :confirming with no" do
    it "returns to :resolving" do
      state = { state: :confirming, collected: {}, customer: nil, provider: nil, services: [] }
      result = described_class.new(state).advance("no")
      expect(result[:agent_state][:state]).to eq(:resolving)
      expect(result[:reply]).to match(/change|cancel/i)
    end
  end

  describe "#advance — :confirming with ambiguous input" do
    it "stays in :confirming and re-prompts" do
      state = { state: :confirming, collected: {}, customer: nil, provider: nil, services: [] }
      result = described_class.new(state).advance("uhh")
      expect(result[:agent_state][:state]).to eq(:confirming)
      expect(result[:reply]).to match(/yes or no/i)
    end
  end

  describe "#advance — :resolving with ambiguous customer" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_session_fields)
        .and_return(customer_name: "Juan", service_names: ["haircut"], provider_name: "John")
      create(:customer_record, name: "Juan Reyes")  # creates a 2nd Juan
    end

    it "raises NeedsClarification" do
      expect {
        described_class.new.advance("start a haircut session for Juan to John")
      }.to raise_error(Assistant::NeedsClarification)
    end
  end

  describe "#advance — :resolving with no matching customer (walk-in auto-create)" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_session_fields)
        .and_return(customer_name: "Maria Cruz", service_names: ["haircut"], provider_name: "John")
    end

    it "marks the customer as new and proceeds to confirmation" do
      result = described_class.new.advance("start a haircut session for Maria Cruz to John")
      expect(result[:agent_state][:state]).to eq(:confirming)
      expect(result[:agent_state][:customer][:new]).to eq(true)
      expect(result[:reply]).to include("Maria Cruz", "new")
    end
  end
end
