# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Agents::IssueInvoiceAgent do
  let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }
  let!(:provider) { create(:provider_profile) }
  let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
  let!(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
  let!(:order) do
    o = Commerce::Order.create!(created_by: event, customer: customer, attendant: provider, status: :draft)
    o.line_items.create!(kind: :service, description: "Haircut", unit_price: service.price, unit_qty: 1, catalog_item: service)
    o.transition_to!(:pending)
    o.transition_to!(:confirmed)
    o.transition_to!(:in_progress)
    o.transition_to!(:checking_out)
    o
  end

  describe "#advance — :resolving → :confirming" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_invoice_fields)
        .and_return(customer_code: customer.code)
    end

    it "resolves the order and asks for confirmation" do
      result = described_class.new.advance("issue invoice for #{customer.code}")
      expect(result[:reply]).to include("Juan Dela Cruz", order.id.to_s)
      expect(result[:agent_state][:state]).to eq(:confirming)
    end
  end

  describe "#advance — :confirming with yes" do
    let(:state) do
      {
        state:     :confirming,
        collected: { customer_code: customer.code },
        order:     { id: order.id }
      }
    end

    it "returns the issue_invoice action" do
      result = described_class.new(state).advance("yes")
      expect(result[:action]).to eq(:issue_invoice)
      expect(result[:params][:order]).to eq(order)
      expect(result[:done]).to be true
    end
  end

  describe "#advance — no checking_out order" do
    let!(:no_order_customer) { create(:customer_record, name: "Maria") }

    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_invoice_fields)
        .and_return(customer_code: no_order_customer.code)
    end

    it "raises NeedsClarification" do
      expect {
        described_class.new.advance("issue invoice for #{no_order_customer.code}")
      }.to raise_error(Assistant::NeedsClarification, /no order|not.+ready/i)
    end
  end
end
