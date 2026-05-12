# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::OrderEditor do
  let(:customer)  { create(:customer_record, name: "Juan Dela Cruz") }
  let(:provider)  { create(:provider_profile, name: "John Santos") }
  let(:service)   { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
  let(:hair_dye)  { create(:catalog_service, name: "Hair Color", price: Money.new(500_00)) }

  let(:event) do
    Calendar::Event.enqueue_and_start!(
      customer: customer, provider: provider, title: "Haircut"
    )
  end

  let(:order) do
    Commerce::Order.create!(
      created_by: event, customer: customer, attendant: provider, status: :draft
    )
  end

  describe ".add!" do
    it "adds a service line item and saves" do
      result = described_class.add!(order: order, catalog_item: service, quantity: 1)
      expect(result[:item]).to be_persisted
      expect(result[:item].description).to eq("Haircut")
      expect(result[:item].kind.to_s).to eq("service")
      expect(result[:order].line_items).to include(result[:item])
    end

    it "honours the quantity argument" do
      result = described_class.add!(order: order, catalog_item: service, quantity: 2)
      expect(result[:item].unit_qty).to eq(2)
    end
  end

  describe ".remove!" do
    it "destroys the named line item and returns the reloaded order" do
      add_result = described_class.add!(order: order, catalog_item: service, quantity: 1)
      line_item  = add_result[:item]

      result = described_class.remove!(order_item: line_item)
      expect(result[:order]).to be_persisted
      expect(Commerce::OrderItem.exists?(line_item.id)).to be(false)
    end
  end
end
