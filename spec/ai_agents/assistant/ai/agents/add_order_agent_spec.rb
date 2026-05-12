# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Agents::AddOrderAgent do
  let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }
  let!(:provider) { create(:provider_profile) }
  let!(:haircut)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
  let!(:dye)      { create(:catalog_service, name: "Hair Color", price: Money.new(500_00)) }
  let!(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
  let!(:order)    { Commerce::Order.create!(created_by: event, customer: customer, attendant: provider) }

  describe "#advance — :resolving → :confirming" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_add_order_fields)
        .and_return(customer_code: customer.code, item_name: "Hair Color", quantity: "1")
    end

    it "resolves and asks for confirmation" do
      result = described_class.new.advance("add hair color to #{customer.code}")
      expect(result[:reply]).to include("Hair Color", customer.code)
      expect(result[:agent_state][:state]).to eq(:confirming)
    end
  end

  describe "#advance — :confirming with yes" do
    let(:state) do
      {
        state:     :confirming,
        collected: { customer_code: customer.code, item_name: "Hair Color", quantity: "1" },
        order:     { id: order.id },
        item:      { id: dye.id, name: "Hair Color", price: "500.00" },
        quantity:  1
      }
    end

    it "returns the add_order_item action with model objects" do
      result = described_class.new(state).advance("yes")
      expect(result[:action]).to eq(:add_order_item)
      expect(result[:params][:order]).to eq(order)
      expect(result[:params][:catalog_item]).to eq(dye)
      expect(result[:params][:quantity]).to eq(1)
      expect(result[:done]).to be true
    end
  end

  describe "#advance — no active order for customer" do
    let!(:no_order_customer) { create(:customer_record, name: "Maria") }

    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_add_order_fields)
        .and_return(customer_code: no_order_customer.code, item_name: "Hair Color", quantity: "1")
    end

    it "raises NeedsClarification" do
      expect {
        described_class.new.advance("add hair color to #{no_order_customer.code}")
      }.to raise_error(Assistant::NeedsClarification, /no active order|not.+in.+session/i)
    end
  end

  describe "#advance — ambiguous catalog item" do
    let!(:other_hair_color) { create(:catalog_service, name: "Hair Color Premium") }

    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_add_order_fields)
        .and_return(customer_code: customer.code, item_name: "Hair Color", quantity: "1")
    end

    it "raises NeedsClarification with candidates" do
      expect {
        described_class.new.advance("add hair color to #{customer.code}")
      }.to raise_error(Assistant::NeedsClarification, /which one|multiple/i)
    end
  end
end
