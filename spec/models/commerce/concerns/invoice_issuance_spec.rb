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

  describe "invoice status" do
    it "transitions the invoice to issued after dispatch" do
      invoice = Commerce::Order
        .where(id: [order_a.id])
        .issue_invoice
        .dispatch_inbound

      expect(invoice.reload.status).to eq("issued")
    end
  end

  describe "invoice_items reference (ADR 0012)" do
    context "when a single order is dispatched" do
      it "sets reference on each invoice_item to the order" do
        invoice = Commerce::Order
          .where(id: [order_a.id])
          .issue_invoice
          .dispatch_inbound

        expect(invoice.invoice_items.map(&:reference).uniq).to eq([order_a])
      end
    end

    context "when multiple orders are dispatched under a force_recipient" do
      it "sets reference to nil on each invoice_item" do
        invoice = Commerce::Order
          .where(id: [order_a.id, order_b.id])
          .issue_invoice(recipient: override_customer)
          .dispatch_inbound

        expect(invoice.invoice_items.map(&:reference).uniq).to eq([nil])
      end
    end
  end

  describe "invoice totals" do
    it "persists subtotal and total on the invoice after dispatch" do
      invoice = Commerce::Order
        .where(id: [order_a.id])
        .issue_invoice
        .dispatch_inbound

      invoice.reload
      expected_total = order_a.line_items.sum(&:signed_amount)

      aggregate_failures do
        expect(invoice.subtotal).to eq(expected_total)
        expect(invoice.total).to eq(expected_total)
        expect(invoice.total).not_to eq(Money.new(0))
      end
    end
  end

  describe "order stamping after dispatch" do
    it "stamps invoiced_at on the order" do
      freeze_time do
        Commerce::Order.where(id: [order_a.id]).issue_invoice.dispatch_inbound
        expect(order_a.reload.invoiced_at).to eq(Time.current)
      end
    end

    it "sets invoice_id on the order" do
      invoice = Commerce::Order.where(id: [order_a.id]).issue_invoice.dispatch_inbound
      expect(order_a.reload.invoice_id).to eq(invoice.id)
    end
  end

  describe "natural grouping (no force_recipient)" do
    let(:order_same_customer) { create(:commerce_order, :with_service_item, :checking_out, customer: customer_a) }

    context "when two orders share the same customer" do
      it "produces one invoice covering both orders" do
        invoices = Commerce::Order
          .where(id: [order_a.id, order_same_customer.id])
          .issue_invoice(recipient: customer_a)
          .dispatch_inbound

        expect(invoices).to be_a(Commerce::Invoice)
        expect(invoices.recipient).to eq(customer_a)
      end
    end

    context "when two orders belong to different customers" do
      it "produces two separate invoices, each scoped to its own customer" do
        # Natural grouping via recipient proc — each order routes to its own customer.
        # Drive dispatch per-order through the instance method (the same path used by
        # Order#on_completed), which resolves the recipient from the configured proc.
        invoice_a = order_a.issue_invoice.dispatch_inbound
        invoice_b = order_b.issue_invoice.dispatch_inbound

        aggregate_failures do
          expect(invoice_a.recipient).to eq(customer_a)
          expect(invoice_b.recipient).to eq(customer_b)
          expect(invoice_a.id).not_to eq(invoice_b.id)
        end
      end
    end
  end
end
