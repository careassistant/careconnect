# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::SessionOrchestrator do
  describe ".start!" do
    let(:customer) { create(:customer_record) }
    let(:provider) { create(:provider_profile) }
    let(:service)  { create(:catalog_service, name: "Haircut") }

    it "creates an event in :in_session, an order in :in_progress, and a line item per service" do
      result = described_class.start!(
        customer: customer, provider: provider, services: [service]
      )

      expect(result[:event]).to be_persisted
      expect(result[:event]).to be_status_in_session

      expect(result[:order]).to be_persisted
      expect(result[:order].status.to_s).to eq("in_progress")
      expect(result[:order].line_items.count).to eq(1)

      line = result[:order].line_items.first
      expect(line.description).to eq("Haircut")
      expect(line.unit_price).to eq(service.price)
      expect(line.unit_qty).to eq(1)
      expect(line.kind.to_s).to eq("service")
    end

    it "creates one line item per service when multiple services are passed" do
      service2 = create(:catalog_service, name: "Hair Color")
      result = described_class.start!(
        customer: customer, provider: provider, services: [service, service2]
      )
      expect(result[:order].line_items.count).to eq(2)
      names = result[:order].line_items.pluck(:description)
      expect(names).to contain_exactly("Haircut", "Hair Color")
    end

    it "uses joined service names as the event title" do
      service2 = create(:catalog_service, name: "Hair Color")
      result = described_class.start!(
        customer: customer, provider: provider, services: [service, service2]
      )
      expect(result[:event].title).to include("Haircut", "Hair Color")
    end

    it "is fully transactional — failure rolls back the order and event" do
      allow_any_instance_of(Commerce::Order).to receive(:transition_to!).and_raise(ActiveRecord::RecordInvalid)
      expect do
        begin
          described_class.start!(customer: customer, provider: provider, services: [service])
        rescue ActiveRecord::RecordInvalid
          # expected
        end
      end.to not_change(Commerce::Order, :count).and not_change(Calendar::Event, :count)
    end

    it "returns customer and provider in the result hash" do
      result = described_class.start!(
        customer: customer, provider: provider, services: [service]
      )
      expect(result[:customer]).to eq(customer)
      expect(result[:provider]).to eq(provider)
    end
  end
end
