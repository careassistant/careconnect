# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::Payment, type: :model do
  subject(:payment) { build(:commerce_payment) }

  describe "validations" do
    it { is_expected.to be_valid }

    it "rejects zero amount" do
      payment.amount_cents = 0
      expect(payment).not_to be_valid
    end

    it "rejects amount exceeding unpaid balance" do
      invoice = create(:commerce_invoice, :issued, total_cents: 50_000)
      payment = build(:commerce_payment, invoice: invoice, amount_cents: 60_000)
      expect(payment).not_to be_valid
      expect(payment.errors[:amount]).to be_present
    end

    it "allows amount equal to unpaid balance" do
      invoice = create(:commerce_invoice, :issued, total_cents: 50_000)
      payment = build(:commerce_payment, invoice: invoice, amount_cents: 50_000)
      expect(payment).to be_valid
    end
  end

  describe "cash payment validations" do
    let(:invoice) { create(:commerce_invoice, :issued, total_cents: 100_000) }

    context "when method is cash" do
      subject(:cash_payment) do
        build(:commerce_payment, invoice: invoice, amount_cents: 50_000, tendered_cents: 60_000, change_cents: 10_000)
      end

      it { is_expected.to be_valid }

      it "requires tendered_cents" do
        cash_payment.tendered_cents = nil
        expect(cash_payment).not_to be_valid
        expect(cash_payment.errors[:tendered_cents]).to be_present
      end

      it "requires change_cents" do
        cash_payment.change_cents = nil
        expect(cash_payment).not_to be_valid
        expect(cash_payment.errors[:change_cents]).to be_present
      end

      it "rejects tendered less than amount" do
        cash_payment.tendered_cents = 40_000
        expect(cash_payment).not_to be_valid
        expect(cash_payment.errors[:tendered_cents]).to be_present
      end

      it "allows tendered equal to amount" do
        cash_payment.tendered_cents = 50_000
        cash_payment.change_cents   = 0
        expect(cash_payment).to be_valid
      end

      it "allows tendered greater than amount" do
        cash_payment.tendered_cents = 80_000
        cash_payment.change_cents   = 30_000
        expect(cash_payment).to be_valid
      end
    end

    context "when method is gcash" do
      subject(:gcash_payment) do
        build(:commerce_payment, :gcash, invoice: invoice, amount_cents: 50_000, tendered_cents: nil, change_cents: nil)
      end

      it "does not require tendered_cents or change_cents" do
        expect(gcash_payment).to be_valid
      end
    end

    context "when method is credit_card" do
      subject(:card_payment) do
        build(:commerce_payment, :credit_card, invoice: invoice, amount_cents: 50_000, tendered_cents: nil, change_cents: nil)
      end

      it "does not require tendered_cents or change_cents" do
        expect(card_payment).to be_valid
      end
    end
  end

  describe "enums" do
    it do
      is_expected.to define_enum_for(:method).with_values(
        cash: "cash",
        credit_card: "credit_card",
        gcash: "gcash"
      ).backed_by_column_of_type(:string)
    end

    it do
      is_expected.to define_enum_for(:status).with_values(
        pending: "pending",
        completed: "completed",
        cancelled: "cancelled",
        failed: "failed"
      ).backed_by_column_of_type(:string)
    end
  end

  describe "#unpaid_amount" do
    let(:invoice) { create(:commerce_invoice, :issued, total_cents: 100_000) }
    let(:payment) { build(:commerce_payment, invoice: invoice, amount_cents: 40_000) }

    it "returns full total when no completed payments" do
      expect(payment.unpaid_amount).to eq(Money.new(100_000, "PHP"))
    end

    it "subtracts completed payments from total" do
      create(:commerce_payment, :completed, invoice: invoice, amount_cents: 30_000)
      expect(payment.unpaid_amount).to eq(Money.new(70_000, "PHP"))
    end

    it "excludes pending payments from the calculation" do
      create(:commerce_payment, invoice: invoice, amount_cents: 30_000) # pending
      expect(payment.unpaid_amount).to eq(Money.new(100_000, "PHP"))
    end
  end

  describe "#refund_amount" do
    it "returns Money.zero" do
      expect(payment.refund_amount).to eq(Money.zero(payment.amount_currency))
    end
  end

  describe "sync_invoice_payment_status! (after_save)" do
    let(:invoice) { create(:commerce_invoice, :issued, total_cents: 100_000) }

    it "transitions invoice to paid when payment covers full total" do
      payment = create(:commerce_payment, :completed, invoice: invoice, amount_cents: 100_000)
      expect(payment.invoice.reload).to be_paid
    end

    it "transitions invoice to partially_paid on partial payment" do
      create(:commerce_payment, :completed, invoice: invoice, amount_cents: 40_000)
      expect(invoice.reload).to be_partially_paid
    end

    it "does not transition invoice when payment is not completed" do
      create(:commerce_payment, invoice: invoice, amount_cents: 100_000) # pending
      expect(invoice.reload).to be_issued
    end

    it "progresses invoice issued → partially_paid → paid across two payments" do
      create(:commerce_payment, :completed, invoice: invoice, amount_cents: 60_000)
      expect(invoice.reload).to be_partially_paid

      create(:commerce_payment, :completed, invoice: invoice, amount_cents: 40_000)
      expect(invoice.reload).to be_paid
    end

    it "transitions invoice to paid when second payment covers remaining balance" do
      create(:commerce_payment, :completed, invoice: invoice, amount_cents: 60_000)
      invoice.reload

      second_payment = create(:commerce_payment, :completed, invoice: invoice, amount_cents: 40_000)
      expect(second_payment.invoice.reload).to be_paid
    end

    it "transitions invoice to paid when pending payment is updated to completed" do
      payment = create(:commerce_payment, invoice: invoice, amount_cents: 100_000) # pending
      expect(invoice.reload).to be_issued

      payment.update!(status: :completed)
      expect(invoice.reload).to be_paid
    end
  end
end
