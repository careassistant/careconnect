# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Agents::RemoveOrderAgent do
  let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }
  let!(:provider) { create(:provider_profile) }
  let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
  let!(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
  let!(:order)    { Commerce::Order.create!(created_by: event, customer: customer, attendant: provider, status: :draft) }
  let!(:line_item) do
    Assistant::AI::OrderEditor.add!(order: order, catalog_item: service, quantity: 1)[:item]
  end

  describe "#advance — :resolving → :confirming" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_remove_order_fields)
        .and_return(customer_code: customer.code, item_name: "Haircut")
    end

    it "resolves and asks for confirmation" do
      result = described_class.new.advance("remove haircut from #{customer.code}")
      expect(result[:reply]).to include("Haircut", customer.code)
      expect(result[:agent_state][:state]).to eq(:confirming)
    end
  end

  describe "#advance — :confirming with yes" do
    let(:state) do
      {
        state:     :confirming,
        collected: { customer_code: customer.code, item_name: "Haircut" },
        order:     { id: order.id },
        item:      { id: line_item.id, name: "Haircut" }
      }
    end

    it "returns the remove_order_item action" do
      result = described_class.new(state).advance("yes")
      expect(result[:action]).to eq(:remove_order_item)
      expect(result[:params][:order_item]).to eq(line_item)
      expect(result[:done]).to be true
    end
  end

  describe "#advance — item not on the order" do
    let!(:other_service) { create(:catalog_service, name: "Massage") }

    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_remove_order_fields)
        .and_return(customer_code: customer.code, item_name: "Massage")
    end

    it "raises NeedsClarification" do
      expect {
        described_class.new.advance("remove massage from #{customer.code}")
      }.to raise_error(Assistant::NeedsClarification, /not.+on|not found/i)
    end
  end
end
