# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::InvoiceIssuance::Dispatch do
  let(:customer_a)        { create(:customer_record) }
  let(:customer_b)        { create(:customer_record) }
  let(:override_customer) { create(:customer_record) }
  let(:order_a)           { create(:commerce_order, :with_service_item, :checking_out, customer: customer_a) }
  let(:order_b)           { create(:commerce_order, :with_service_item, :checking_out, customer: customer_b) }

  describe "force_recipient" do
    it "groups all orders under the given customer, producing one invoice" do
      invoice = Commerce::Order
        .where(id: [order_a.id, order_b.id])
        .issue_invoice(recipient: override_customer)
        .dispatch_inbound

      expect(invoice).to be_a(Commerce::Invoice)
      expect(invoice.recipient).to eq(override_customer)
      expect(invoice.invoice_items).not_to be_empty
    end

    it "raises ArgumentError when multi-order and no recipient is given" do
      expect {
        Commerce::Order
          .where(id: [order_a.id, order_b.id])
          .issue_invoice
          .dispatch_inbound
      }.to raise_error(ArgumentError, "recipient required for multi-order invoices")
    end

    it "does not raise when a single order is given without a recipient" do
      expect {
        Commerce::Order
          .where(id: [order_a.id])
          .issue_invoice
          .dispatch_inbound
      }.not_to raise_error
    end
  end
end
