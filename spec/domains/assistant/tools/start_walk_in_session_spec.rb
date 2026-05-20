# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::StartWalkInSession do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    let!(:john) { create(:customer_record, name: "John Smith") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, name: "Haircut", code: "HAIRCUT") }

    it "creates a Calendar::Event with status :in_session" do
      expect do
        described_class.new.execute(
          customer_id: john.id,
          provider_id: alice.id,
          service_codes: ["HAIRCUT"]
        )
      end.to change(Calendar::Event, :count).by(1)

      expect(Calendar::Event.order(:created_at).last.status.to_s).to eq("in_session")
    end

    it "returns event_code, order_code, summary" do
      result = described_class.new.execute(
        customer_id: john.id,
        provider_id: alice.id,
        service_codes: ["HAIRCUT"]
      )
      expect(result[:event_code]).to be_present
      expect(result[:order_code]).to be_present
      expect(result[:summary]).to match(/walk-in/i)
    end

    it "returns customer_not_found when customer_id invalid" do
      result = described_class.new.execute(
        customer_id: 0,
        provider_id: alice.id,
        service_codes: ["HAIRCUT"]
      )
      expect(result).to include(error: "customer_not_found")
    end

    it "returns provider_not_found when provider_id invalid" do
      result = described_class.new.execute(
        customer_id: john.id,
        provider_id: 0,
        service_codes: ["HAIRCUT"]
      )
      expect(result).to include(error: "provider_not_found")
    end

    it "returns service_unavailable when a service code is unknown" do
      result = described_class.new.execute(
        customer_id: john.id,
        provider_id: alice.id,
        service_codes: ["NOSUCH"]
      )
      expect(result).to include(error: "service_unavailable")
      expect(result[:codes]).to include("NOSUCH")
    end
  end
end
