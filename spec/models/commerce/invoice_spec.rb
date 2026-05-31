# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::Invoice, type: :model do
  subject(:invoice) { build(:commerce_invoice) }

  describe "validations" do
    it { is_expected.to be_valid }
  end

  describe "enums" do
    it do
      is_expected.to define_enum_for(:status).with_values(
        draft: "draft",
        issued: "issued",
        partially_paid: "partially_paid",
        paid: "paid",
        void: "void",
        disputed: "disputed",
        written_off: "written_off"
      ).backed_by_column_of_type(:string)
    end

    it do
      is_expected.to define_enum_for(:direction).with_values(
        inbound: "inbound",
        outbound: "outbound"
      ).backed_by_column_of_type(:string)
    end

    it "defaults to draft" do
      expect(invoice).to be_draft
    end
  end

  describe "#receipt_number" do
    it "assigns a sequential invoice number on create" do
      invoice.save!
      expect(invoice.receipt_number).to match(/\AINV-\d{4}-\d{4,}\z/)
    end

    it "includes the current year" do
      invoice.save!
      expect(invoice.receipt_number).to start_with("INV-#{Time.current.year}-")
    end

    it "increments sequentially" do
      invoice.save!
      second     = create(:commerce_invoice)
      first_num  = invoice.receipt_number.split("-").last.to_i
      second_num = second.receipt_number.split("-").last.to_i
      expect(second_num).to eq(first_num + 1)
    end
  end

  describe "#transition_to!" do
    before { invoice.save! }

    it "transitions draft → issued" do
      invoice.transition_to!(:issued)
      expect(invoice).to be_issued
    end

    it "transitions issued → paid" do
      invoice.transition_to!(:issued)
      invoice.transition_to!(:paid)
      expect(invoice).to be_paid
    end

    it "transitions issued → partially_paid → paid" do
      invoice.transition_to!(:issued)
      invoice.transition_to!(:partially_paid)
      invoice.transition_to!(:paid)
      expect(invoice).to be_paid
    end

    it "rejects invalid transitions" do
      expect { invoice.transition_to!(:paid) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(invoice.errors[:status]).to be_present
    end

    it "rejects transitions from terminal states" do
      invoice.transition_to!(:issued)
      invoice.transition_to!(:void)
      expect { invoice.transition_to!(:issued) }.to raise_error(ActiveRecord::RecordInvalid)
    end

    it "stamps issued_at on transition to issued" do
      invoice.transition_to!(:issued)
      expect(invoice.issued_at).to be_present
    end

    it "stamps paid_at on transition to paid" do
      invoice.transition_to!(:issued)
      invoice.transition_to!(:paid)
      expect(invoice.paid_at).to be_present
    end

    it "stamps void_at on transition to void" do
      invoice.transition_to!(:issued)
      invoice.transition_to!(:void)
      expect(invoice.void_at).to be_present
    end

    it "stamps partially_paid_at on transition to partially_paid" do
      invoice.transition_to!(:issued)
      invoice.transition_to!(:partially_paid)
      expect(invoice.partially_paid_at).to be_present
    end
  end

  describe "#customer_invoice?" do
    it "returns true for inbound invoice with customer recipient" do
      invoice = build(:commerce_invoice, :inbound)
      expect(invoice).to be_customer_invoice
    end

    it "returns false for outbound invoice" do
      invoice = build(:commerce_invoice, :outbound)
      expect(invoice).not_to be_customer_invoice
    end
  end

  describe "#payout_invoice?" do
    it "returns true for outbound invoice with provider recipient" do
      invoice = build(:commerce_invoice, :outbound)
      expect(invoice).to be_payout_invoice
    end

    it "returns false for inbound invoice" do
      invoice = build(:commerce_invoice, :inbound)
      expect(invoice).not_to be_payout_invoice
    end
  end

  describe "on_paid callback" do
    context "when inbound invoice is paid" do
      let(:invoice) { create(:commerce_invoice, :inbound, :issued) }

      it "calls generate_commissions!" do
        expect(Commerce::Commission).to receive(:generate_from).with(invoice)
        invoice.transition_to!(:paid)
      end
    end

    context "when inbound invoice is paid (generate_commissions! integration)" do
      let(:attendant) { create(:provider_profile) }
      let(:catalog_service) { create(:catalog_service, price: Money.new(1_000_00), commission_rate: 20, max_commission_rate: 40) }
      let(:customer) { create(:customer_record) }
      let(:invoice) { create(:commerce_invoice, :inbound, :issued, recipient: customer) }
      let(:order) { create(:commerce_order, attendant: attendant, invoice: invoice) }

      before do
        create(
          :commerce_order_item,
          :service,
          order: order,
          catalog_item: catalog_service,
          unit_price: Money.new(1_000_00)
        )
        order.reload
      end

      it "creates a debit commission for each order attendant" do
        expect { invoice.transition_to!(:paid) }.to change(Commerce::Commission, :count).by(1)
        expect(Commerce::Commission.last).to be_debit
        expect(Commerce::Commission.last.recipient).to eq(attendant)
      end
    end

    context "when outbound payout invoice is paid" do
      let(:provider) { create(:provider_profile) }
      let(:invoice) { create(:commerce_invoice, :outbound, :issued, recipient: provider) }

      it "settles commissions" do
        expect(invoice).to receive(:settle_commissions!)
        invoice.transition_to!(:paid)
      end
    end

    context "when outbound refund invoice is paid" do
      let(:customer) { create(:customer_record) }
      let(:invoice) { create(:commerce_invoice, :outbound, :issued, recipient: customer) }

      it "calls generate_commissions!" do
        expect(Commerce::Commission).to receive(:generate_from).with(invoice)
        invoice.transition_to!(:paid)
      end
    end
  end

  describe "cashier auto-attribution" do
    let(:account) { create(:account) }

    after { Current.reset }

    it "assigns Current.cashier on create when none is given" do
      cashier = create(:commerce_cashier, account: account)
      Current.cashier = cashier
      expect(create(:commerce_invoice).cashier).to eq(cashier)
    end

    it "keeps an explicitly provided cashier" do
      explicit = create(:commerce_cashier, account: account)
      Current.cashier = create(:commerce_cashier, account: create(:account))
      expect(create(:commerce_invoice, cashier: explicit).cashier).to eq(explicit)
    end

    it "does not reassign on update" do
      invoice = create(:commerce_invoice)
      Current.cashier = create(:commerce_cashier, account: account)
      invoice.update!(total_cents: 100)
      expect(invoice.reload.cashier).to be_nil
    end
  end
end
