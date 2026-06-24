# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::Order, type: :model do
  subject(:order) { build(:commerce_order) }

  describe "validations" do
    it { is_expected.to be_valid }
  end

  describe "#receipt_number" do
    it "assigns a sequential order number on create" do
      order.save!
      expect(order.receipt_number).to match(/\AORD-\d{4}-\d{4,}\z/)
    end

    it "includes the current year" do
      order.save!
      expect(order.receipt_number).to start_with("ORD-#{Time.current.year}-")
    end

    it "increments sequentially" do
      order.save!
      second_order = create(:commerce_order)
      first_num    = order.receipt_number.split("-").last.to_i
      second_num   = second_order.receipt_number.split("-").last.to_i
      expect(second_num).to eq(first_num + 1)
    end
  end

  describe "enums" do
    it do
      is_expected.to define_enum_for(:status).with_values(
        draft: "draft",
        pending: "pending",
        confirmed: "confirmed",
        in_progress: "in_progress",
        checking_out: "checking_out",
        completed: "completed",
        cancelled: "cancelled",
        refunded: "refunded"
      ).backed_by_column_of_type(:string)
    end

    it "defaults to draft" do
      expect(order).to be_draft
    end
  end

  describe "#transition_to!" do
    before do
      order.save!
      create(:commerce_order_item, :service, order: order)
      order.reload
    end

    it "transitions through valid states" do
      order.transition_to!(:pending)
      expect(order).to be_pending

      order.transition_to!(:confirmed)
      expect(order).to be_confirmed
    end

    it "rejects invalid transitions" do
      expect { order.transition_to!(:completed) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(order.errors[:status]).to be_present
    end

    it "rejects in_progress → completed (must go through checking_out)" do
      order.transition_to!(:pending)
      order.transition_to!(:confirmed)
      order.transition_to!(:in_progress)
      expect { order.transition_to!(:completed) }
        .to raise_error(ActiveRecord::RecordInvalid, /cannot transition from in_progress to completed/)
    end

    it "allows cancellation from most states" do
      order.transition_to!(:pending)
      order.update!(status: :cancelled, cancellation_reason: "Customer request")
      expect(order).to be_cancelled
    end

    it "stamps pending_at on transition to pending" do
      order.transition_to!(:pending)
      expect(order.pending_at).to be_present
    end

    it "stamps confirmed_at on transition to confirmed" do
      order.transition_to!(:pending)
      order.transition_to!(:confirmed)
      expect(order.confirmed_at).to be_present
    end

    it "stamps in_progress_at on transition to in_progress" do
      order.transition_to!(:pending)
      order.transition_to!(:confirmed)
      order.transition_to!(:in_progress)
      expect(order.in_progress_at).to be_present
    end

    it "stamps completed_at on transition to completed" do
      order.transition_to!(:pending)
      order.transition_to!(:confirmed)
      order.transition_to!(:in_progress)
      order.transition_to!(:checking_out)
      allow(order).to receive(:on_completed)
      order.transition_to!(:completed)
      expect(order.completed_at).to be_present
    end

    it "stamps cancelled_at on transition to cancelled" do
      order.transition_to!(:pending)
      order.update!(status: :cancelled, cancellation_reason: "No longer needed")
      expect(order.cancelled_at).to be_present
    end
  end

  describe "cancellation" do
    before do
      order.save!
      create(:commerce_order_item, :service, order: order)
      order.reload
      order.transition_to!(:pending)
    end

    it "requires cancellation_reason when cancelled" do
      order.status = :cancelled
      expect(order).not_to be_valid
      expect(order.errors[:cancellation_reason]).to be_present
    end

    it "saves with cancellation_reason and cancelled_by" do
      order.update!(status: :cancelled, cancellation_reason: "Duplicate order", cancelled_by: order.customer)
      expect(order.cancellation_reason).to eq("Duplicate order")
      expect(order.cancelled_by).to eq(order.customer)
    end
  end

  describe "#modifiable?" do
    before { order.save! }

    it "returns true for draft" do
      expect(order).to be_modifiable
    end

    it "returns true for checking_out" do
      order.update_column(:status, "checking_out")
      expect(order).to be_modifiable
    end

    it "returns false for completed" do
      order.update_column(:status, "completed")
      expect(order).not_to be_modifiable
    end

    it "returns false for cancelled" do
      order.update_column(:status, "cancelled")
      expect(order).not_to be_modifiable
    end

    it "returns false for refunded" do
      order.update_column(:status, "refunded")
      expect(order).not_to be_modifiable
    end
  end

  describe "line items presence validation" do
    before { order.save! }

    it "rejects transition from draft without line items" do
      expect { order.transition_to!(:pending) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(order.errors[:line_items]).to be_present
    end

    it "allows cancellation without line items" do
      order.update!(status: :cancelled, cancellation_reason: "Changed mind")
      expect(order).to be_cancelled
    end
  end

  describe "#issue_invoice" do
    before do
      order.save!
      create(:commerce_order_item, :service, order: order, unit_price: Money.new(5000), unit_qty: 2)
      create(:commerce_order_item, :tax, order: order, unit_price: Money.new(500), unit_qty: 1)
      create(:commerce_order_item, :discount, order: order, unit_price: Money.new(1000), unit_qty: 1)
      order.reload
    end

    let(:invoice) { order.issue_invoice.dispatch_inbound }

    it "creates an inbound invoice for the customer" do
      expect(invoice).to be_a(Commerce::Invoice)
      expect(invoice).to be_inbound
      expect(invoice.recipient).to eq(order.customer)
    end

    it "assigns a receipt number" do
      expect(invoice.receipt_number).to match(/\AINV-\d{4}-\d{4,}\z/)
    end

    it "creates invoice items grouped by kind" do
      kinds = invoice.invoice_items.pluck(:kind)
      expect(kinds).to contain_exactly("core", "charges", "deduction")
    end

    it "sets core invoice item as debit with correct amount" do
      core_item = invoice.invoice_items.find_by(kind: :core)
      expect(core_item).to be_debit
      expect(core_item.amount).to eq(Money.new(10_000)) # 5000 * 2
    end

    it "sets charges invoice item as debit with correct amount" do
      charges_item = invoice.invoice_items.find_by(kind: :charges)
      expect(charges_item).to be_debit
      expect(charges_item.amount).to eq(Money.new(500))
    end

    it "sets deduction invoice item as credit (discounts reduce total)" do
      deduction_item = invoice.invoice_items.find_by(kind: :deduction)
      expect(deduction_item).to be_credit
      expect(deduction_item.amount).to eq(Money.new(1000))
    end

    it "sets the order as reference on invoice items" do
      invoice.invoice_items.each do |item|
        expect(item.reference).to eq(order)
      end
    end

    it "calculates invoice subtotal from core items" do
      expect(invoice.subtotal).to eq(Money.new(10_000))
    end

    it "calculates invoice total from all items" do
      # core(+10000 debit) + charges(+500 debit) + deduction(-1000 credit) = 9500
      expect(invoice.total).to eq(Money.new(9500))
    end

    it "stamps invoiced_at on the order" do
      invoice
      order.reload
      expect(order.invoiced_at).to be_present
    end

    it "wraps everything in a transaction" do
      allow(Commerce::Invoice).to receive(:create!).and_call_original
      allow_any_instance_of(Commerce::Invoice).to receive(:update!).and_raise(ActiveRecord::RecordInvalid)

      expect { order.issue_invoice.dispatch_inbound }.to raise_error(ActiveRecord::RecordInvalid)
      expect(Commerce::Invoice.count).to eq(0)
    end
  end

  describe "line_items totals" do
    before { order.save! }

    let!(:service_item) do
      create(:commerce_order_item, :service, order: order, unit_price: Money.new(5000), unit_qty: 2)
    end

    let!(:tax_item) do
      create(:commerce_order_item, :tax, order: order, unit_price: Money.new(500), unit_qty: 1)
    end

    let!(:discount_item) do
      create(:commerce_order_item, :discount, order: order, unit_price: Money.new(1000), unit_qty: 1)
    end

    before { order.reload }

    it "calculates subtotal from core kinds" do
      expect(order.line_items.subtotal).to eq(service_item.signed_amount)
    end

    it "calculates adjustments_total from adjustment kinds" do
      expected = tax_item.signed_amount + discount_item.signed_amount
      expect(order.line_items.adjustments_total).to eq(expected)
    end

    it "calculates total as subtotal + adjustments" do
      expect(order.line_items.total).to eq(order.line_items.subtotal + order.line_items.adjustments_total)
    end

    it "calculates total_taxes" do
      expect(order.line_items.total_taxes).to eq(tax_item.signed_amount)
    end

    it "calculates total_discounts" do
      expect(order.line_items.total_discounts).to eq(discount_item.signed_amount)
    end
  end

  describe "line_items ordering" do
    let(:persisted_order) { create(:commerce_order) }

    it "returns line items ordered by created_at" do
      # Insert out of creation order, then back-date created_at to control it.
      later   = create(:commerce_order_item, :service, order: persisted_order, description: "Later")
      earlier = create(:commerce_order_item, :service, order: persisted_order, description: "Earlier")

      later.update_column(:created_at, 2.minutes.ago)
      earlier.update_column(:created_at, 5.minutes.ago)

      expect(persisted_order.reload.line_items.map(&:description)).to eq(%w[Earlier Later])
    end
  end

  describe "#on_completed (integration)" do
    let(:attendant) { create(:provider_profile) }
    let(:catalog_service) { create(:catalog_service, price: Money.new(1_000_00), commission_rate: 20, max_commission_rate: 40) }
    let(:order) { create(:commerce_order, attendant: attendant) }

    before do
      create(
        :commerce_order_item,
        :service,
        order: order,
        catalog_item: catalog_service,
        unit_price: Money.new(1_000_00)
      )
      order.reload
      order.transition_to!(:pending)
      order.transition_to!(:confirmed)
      order.transition_to!(:in_progress)
      order.transition_to!(:checking_out)
    end

    it "creates an inbound invoice for the customer" do
      expect { order.transition_to!(:completed) }.to change(Commerce::Invoice, :count).by(1)
      expect(Commerce::Invoice.last).to be_inbound
      expect(Commerce::Invoice.last.recipient).to eq(order.customer)
    end

    it "sets invoice_id on the order" do
      order.transition_to!(:completed)
      expect(order.reload.invoice_id).to be_present
    end

    it "stamps invoiced_at on the order" do
      order.transition_to!(:completed)
      expect(order.reload.invoiced_at).to be_present
    end

    it "does not create a duplicate invoice if on_completed fires again" do
      order.transition_to!(:completed)
      order.reload
      expect { order.send(:on_completed) }.not_to change(Commerce::Invoice, :count)
    end

    it "creates commissions when the generated invoice is paid" do
      order.transition_to!(:completed)
      invoice = order.reload.invoice
      invoice.transition_to!(:issued)
      expect { invoice.transition_to!(:paid) }.to change(Commerce::Commission, :count).by(1)
      expect(Commerce::Commission.last.recipient).to eq(attendant)
      expect(Commerce::Commission.last).to be_debit
    end
  end

  describe "persisted subtotal and total columns" do
    before { order.save! }

    let!(:service_item) { create(:commerce_order_item, :service, order: order, unit_price: Money.new(5_000), unit_qty: 2) }
    let!(:tax_item) { create(:commerce_order_item, :tax, order: order, unit_price: Money.new(500), unit_qty: 1) }
    let!(:discount_item) { create(:commerce_order_item, :discount, order: order, unit_price: Money.new(1_000), unit_qty: 1) }

    before do
      order.reload
      order.save! # triggers recalculate_totals with items loaded
      order.reload
    end

    it "persists subtotal matching core items sum" do
      expect(order.subtotal).to eq(order.line_items.subtotal)
      expect(order.subtotal).to eq(Money.new(10_000))
    end

    it "persists total matching all items sum" do
      expect(order.total).to eq(order.line_items.total)
      expect(order.total).to eq(Money.new(9_500))
    end
  end

  describe ".issue_invoice (multi-order dispatch grouping)" do
    def build_order_with_item(customer)
      order = create(:commerce_order, customer: customer)
      create(:commerce_order_item, :service, order: order, unit_price: Money.new(5_000), unit_qty: 1)
      order.reload
    end

    context "two orders for the same customer with explicit recipient" do
      let(:customer) { create(:customer_record) }
      let!(:order_one) { build_order_with_item(customer) }
      let!(:order_two) { build_order_with_item(customer) }

      it "creates a single invoice" do
        expect do
          Commerce::Order.issue_invoice([order_one, order_two], recipient: customer).dispatch_inbound
        end.to change(Commerce::Invoice, :count).by(1)
      end

      it "assigns the same invoice_id to both orders" do
        Commerce::Order.issue_invoice([order_one, order_two], recipient: customer).dispatch_inbound
        expect(order_one.reload.invoice_id).to eq(order_two.reload.invoice_id)
      end

      it "sets the customer as recipient" do
        invoice = Commerce::Order.issue_invoice([order_one, order_two], recipient: customer).dispatch_inbound
        expect(invoice.recipient).to eq(customer)
      end
    end

    context "two orders for different customers invoiced separately" do
      let(:customer_a) { create(:customer_record) }
      let(:customer_b) { create(:customer_record) }
      let!(:order_a) { build_order_with_item(customer_a) }
      let!(:order_b) { build_order_with_item(customer_b) }

      it "creates two separate invoices" do
        expect do
          order_a.issue_invoice.dispatch_inbound
          order_b.issue_invoice.dispatch_inbound
        end.to change(Commerce::Invoice, :count).by(2)
      end

      it "assigns different invoice_ids to each order" do
        order_a.issue_invoice.dispatch_inbound
        order_b.issue_invoice.dispatch_inbound
        expect(order_a.reload.invoice_id).not_to eq(order_b.reload.invoice_id)
      end

      it "raises ArgumentError when passing multiple orders without a recipient" do
        expect do
          Commerce::Order.issue_invoice([order_a, order_b]).dispatch_inbound
        end.to raise_error(ArgumentError, "recipient required for multi-order invoices")
      end
    end
  end

  describe "line_items.add" do
    before { order.save! }

    context "with a fixed amount service item" do
      let(:item) do
        {
          "kind" => "service",
          "amount" => {"unit_price" => Money.new(5_000)},
          "unit_qty" => 3
        }
      end

      it "builds a fixed service line item with correct amount" do
        record = order.line_items.add(item)
        expect(record).to be_service
        expect(record).to be_fixed
        expect(record.unit_price).to eq(Money.new(5_000))
        expect(record.unit_qty).to eq(3)
        expect(record.amount).to eq(Money.new(15_000))
      end

      it "generates a default description from kind and signed_amount" do
        record = order.line_items.add(item)
        expect(record.description).to eq("service #{record.signed_amount}")
      end

      it "uses a custom description when provided" do
        record = order.line_items.add(item.merge("description" => "Haircut"))
        expect(record.description).to eq("Haircut")
      end

      it "converts a raw integer unit_price to a Money object" do
        raw_item = item.merge("amount" => {"unit_price" => 5_000})
        record = order.line_items.add(raw_item)
        expect(record.unit_price).to be_a(Money)
        expect(record.unit_price).to eq(Money.new(5_000))
      end
    end

    context "with a percentage tax item" do
      let(:item) do
        {
          "kind" => "tax",
          "amount" => {"percent" => Money.new(12)}
        }
      end

      it "builds a percentage tax line item" do
        record = order.line_items.add(item)
        expect(record).to be_tax
        expect(record).to be_percentage
        expect(record.unit_price).to eq(Money.new(12))
      end

      it "defaults unit_qty to 1" do
        record = order.line_items.add(item)
        expect(record.unit_qty).to eq(1)
      end

      it "generates a default description with percentage display" do
        record = order.line_items.add(item)
        expect(record.description).to eq("tax #{record.percentage_display}")
      end

      it "uses a custom description when provided" do
        record = order.line_items.add(item.merge("description" => "VAT 12%"))
        expect(record.description).to eq("VAT 12%")
      end
    end

    context "with a fixed discount item" do
      let(:item) do
        {
          "kind" => "discount",
          "amount" => {"unit_price" => Money.new(1_000)}
        }
      end

      it "builds a credit-direction discount" do
        record = order.line_items.add(item)
        order.save!
        record.reload
        expect(record).to be_discount
        expect(record).to be_credit
      end

      it "computes the correct signed_amount" do
        record = order.line_items.add(item)
        expect(record.amount).to eq(Money.new(1_000))
      end
    end

    context "with a percentage discount item" do
      let(:item) do
        {
          "kind" => "discount",
          "amount" => {"percent" => Money.new(10)}
        }
      end

      it "builds a percentage discount line item" do
        record = order.line_items.add(item)
        expect(record).to be_discount
        expect(record).to be_percentage
        expect(record.description).to include("discount")
      end
    end

    it "persists the built record when the order is saved" do
      item = {
        "kind" => "service",
        "amount" => {"unit_price" => Money.new(2_000)},
        "description" => "Consultation"
      }
      order.line_items.add(item)
      expect { order.save! }.to change(Commerce::OrderItem, :count).by(1)
    end
  end

  describe "percentage adjustment persistence" do
    before { order.save! }

    let!(:service_item) do
      create(:commerce_order_item, :service, order: order, unit_price: Money.new(10_000), unit_qty: 1)
    end

    let!(:tax_item) do
      create(
        :commerce_order_item,
        :tax,
        order: order,
        amount_type: :percentage,
        unit_price: Money.new(12) # 12%
      )
    end

    it "persists base_amount on percentage line items when order is saved" do
      order.reload
      order.save!
      tax_item.reload

      expect(tax_item.base_amount).to eq(Money.new(10_000))
      expect(tax_item.amount).to eq(Money.new(10_000) * 0.12)
    end
  end

  describe "cashier auto-attribution" do
    let(:account) { create(:account) }

    after { Current.reset }

    it "assigns Current.cashier on create when none is given" do
      cashier = create(:commerce_cashier, account: account)
      Current.cashier = cashier
      expect(create(:commerce_order).cashier).to eq(cashier)
    end

    it "keeps an explicitly provided cashier" do
      explicit = create(:commerce_cashier, account: account)
      Current.cashier = create(:commerce_cashier, account: create(:account))
      expect(create(:commerce_order, cashier: explicit).cashier).to eq(explicit)
    end

    it "does not reassign on update" do
      order = create(:commerce_order) # no cashier in context
      Current.cashier = create(:commerce_cashier, account: account)
      order.update!(total_cents: 100)
      expect(order.reload.cashier).to be_nil
    end
  end

  context "with hash id concern" do
    let(:customer) { create(:customer_record) }
    let(:order)    { create(:commerce_order, customer: customer) }

    describe "#hashid" do
      it "starts with the string prefix 'O'" do
        expect(order.hashid).to start_with("O")
      end

      it "has a non-empty encoded portion after the prefix" do
        encoded_portion = order.hashid.sub(/\AO/, "")
        expect(encoded_portion).not_to be_empty
      end

      it "is deterministic — same order always returns the same value" do
        expect(order.hashid).to eq(order.hashid)
      end
    end

    describe ".find_by_hashid" do
      context "with a single hashid string" do
        it "round-trips: decodes back to the original order" do
          expect(Commerce::Order.find_by_hashid(order.hashid)).to eq(order)
        end
      end

      context "with an array of hashids" do
        let(:order_b) { create(:commerce_order, customer: customer) }

        it "returns all matching orders" do
          results = Commerce::Order.find_by_hashid([order.hashid, order_b.hashid])
          expect(results).to contain_exactly(order, order_b)
        end
      end
    end

    describe "uniqueness across records" do
      let(:other_order) { create(:commerce_order, customer: customer) }

      it "produces different hashids for different orders" do
        expect(order.hashid).not_to eq(other_order.hashid)
      end
    end
  end
end
