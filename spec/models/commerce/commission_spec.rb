# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::Commission, type: :model do
  subject(:commission) { build(:commerce_commission) }

  describe "validations" do
    it { is_expected.to be_valid }
  end

  describe "enums" do
    it do
      is_expected.to define_enum_for(:status).with_values(
        pending: "pending",
        approved: "approved",
        partially_paid: "partially_paid",
        paid: "paid",
        cancelled: "cancelled"
      ).backed_by_column_of_type(:string)
    end

    it do
      is_expected.to define_enum_for(:direction).with_values(
        debit: "debit",
        credit: "credit"
      ).backed_by_column_of_type(:string)
    end
  end

  describe "#signed_amount" do
    it "returns positive for debit commission" do
      commission.direction = :debit
      expect(commission.signed_amount).to eq(commission.commission_amount)
    end

    it "returns negative for credit commission" do
      commission.direction = :credit
      expect(commission.signed_amount).to eq(-commission.commission_amount)
    end
  end

  describe "#total_payout_amount" do
    it "sums commission_amount and tip_amount" do
      commission.commission_amount_cents = 15_000
      commission.tip_amount_cents        = 5_000
      expect(commission.total_payout_amount).to eq(Money.new(20_000, "PHP"))
    end
  end

  describe "#paid_amount" do
    let(:commission) { create(:commerce_commission) }

    it "returns zero when no payouts exist" do
      expect(commission.paid_amount).to eq(Money.new(0, "PHP"))
    end

    it "sums all commission payout amounts" do
      create(:commerce_commission_payout, commission: commission, amount_cents: 5_000)
      create(:commerce_commission_payout, commission: commission, amount_cents: 3_000)
      expect(commission.paid_amount).to eq(Money.new(8_000, "PHP"))
    end
  end

  describe "#remaining_amount" do
    let(:commission) { create(:commerce_commission, commission_amount_cents: 15_000, tip_amount_cents: 0) }

    it "equals total_payout_amount when no payouts" do
      expect(commission.remaining_amount).to eq(Money.new(15_000, "PHP"))
    end

    it "decreases as payouts are added" do
      create(:commerce_commission_payout, commission: commission, amount_cents: 5_000)
      expect(commission.remaining_amount).to eq(Money.new(10_000, "PHP"))
    end
  end

  describe "#recalculate_payment_status!" do
    let(:commission) { create(:commerce_commission, commission_amount_cents: 15_000, tip_amount_cents: 0) }

    it "stays pending when no payouts" do
      commission.recalculate_payment_status!
      expect(commission.reload).to be_pending
    end

    it "becomes partially_paid when partially covered" do
      create(:commerce_commission_payout, commission: commission, amount_cents: 5_000)
      commission.recalculate_payment_status!
      expect(commission.reload).to be_partially_paid
    end

    it "becomes paid when fully covered" do
      create(:commerce_commission_payout, commission: commission, amount_cents: 15_000)
      commission.recalculate_payment_status!
      expect(commission.reload).to be_paid
    end
  end

  describe ".generate_from" do
    let(:attendant) { create(:provider_profile, commission_modifier: 5) }
    let(:catalog_service) { create(:catalog_service, price: Money.new(1_000_00), commission_rate: 20, max_commission_rate: 40) }
    let(:invoice) { create(:commerce_invoice, :inbound) }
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

    context "with inbound invoice" do
      it "creates a debit commission for the order attendant" do
        expect { described_class.generate_from(invoice) }
          .to change(described_class, :count).by(1)
        expect(described_class.last).to be_debit
      end

      it "sets the recipient to the order attendant" do
        described_class.generate_from(invoice)
        expect(described_class.last.recipient).to eq(attendant)
      end

      it "calculates commission_amount from rate + modifier" do
        # effective_rate = 20 + 5 = 25%, PHP 1000 * 25% = PHP 250
        described_class.generate_from(invoice)
        expect(described_class.last.commission_amount).to eq(Money.new(25_000, "PHP"))
      end

      it "records base_amount from the core line item" do
        described_class.generate_from(invoice)
        expect(described_class.last.base_amount).to eq(Money.new(1_000_00, "PHP"))
      end

      it "caps commission at max_commission_amount" do
        # max_commission_rate 40% of PHP 1000 price = PHP 400
        # modifier = 40 → effective 60%, computed PHP 1000 * 60% = PHP 600 → capped to PHP 400
        high_modifier_attendant = create(:provider_profile, commission_modifier: 40)
        order.update_columns(attendant_id: high_modifier_attendant.id, attendant_type: "Provider::Profile")
        described_class.generate_from(invoice)
        expect(described_class.last.commission_amount).to eq(Money.new(40_000, "PHP"))
      end

      it "skips orders without an attendant" do
        order.update_columns(attendant_id: nil, attendant_type: nil)
        expect { described_class.generate_from(invoice) }.not_to change(described_class, :count)
      end

      it "skips line items without a catalog_item" do
        create(:commerce_order_item, :service, order: order, catalog_item: nil, unit_price: Money.new(50_000))
        order.reload
        described_class.generate_from(invoice)
        # Commission only counts the item with a catalog_item
        expect(described_class.last.base_amount).to eq(Money.new(1_000_00, "PHP"))
      end

      it "passes through tip amount 100%" do
        create(:commerce_order_item, :tip, order: order, unit_price: Money.new(20_000))
        order.reload
        described_class.generate_from(invoice)
        expect(described_class.last.tip_amount).to eq(Money.new(20_000, "PHP"))
      end
    end

    context "with outbound refund invoice" do
      let(:refund_invoice) do
        create(:commerce_invoice, :outbound, recipient: create(:customer_record)).tap do |inv|
          create(:commerce_invoice_item, invoice: inv, kind: :core, reference: order)
        end
      end

      it "creates a credit commission" do
        expect { described_class.generate_from(refund_invoice) }
          .to change(described_class, :count).by(1)
        expect(described_class.last).to be_credit
      end

      it "navigates orders via invoice_item references" do
        described_class.generate_from(refund_invoice)
        expect(described_class.last.recipient).to eq(attendant)
      end
    end
  end
end
