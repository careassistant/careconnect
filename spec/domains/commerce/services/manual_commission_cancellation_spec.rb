# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::ManualCommissionCancellation do
  let(:provider) { create(:provider_profile) }

  def manual_commission(amount_cents: 18_400_00, earned_on: Date.current - 30)
    Commerce::ManualCommissionEntry.new(
      provider: provider,
      amount: Money.new(amount_cents, "PHP"),
      earned_on: earned_on
    ).call
  end

  describe "#call" do
    it "cancels the commission and stamps cancelled_at" do
      commission = manual_commission

      described_class.new(commission: commission).call

      expect(commission.reload.status).to eq("cancelled")
      expect(commission.cancelled_at).to be_present
    end

    it "refuses to cancel an order-derived commission" do
      commission = create(:commerce_commission)

      expect { described_class.new(commission: commission).call }
        .to raise_error(described_class::NotManual)
      expect(commission.reload.status).to eq("pending")
    end

    it "refuses to cancel a guarantee commission" do
      commission = create(:commerce_commission, :guarantee)

      expect { described_class.new(commission: commission).call }
        .to raise_error(described_class::NotManual)
    end

    it "refuses to cancel a commission that already has a payout" do
      commission     = manual_commission
      payout_invoice = create(:commerce_invoice, :outbound, recipient: provider)
      Commerce::CommissionPayout.create!(
        commission: commission,
        invoice: payout_invoice,
        amount: Money.new(1_000_00, "PHP")
      )

      expect { described_class.new(commission: commission).call }
        .to raise_error(described_class::AlreadyPaid)
    end

    it "leaves the anchor invoice untouched" do
      commission = manual_commission
      invoice    = commission.invoice

      described_class.new(commission: commission).call

      expect(invoice.reload).to be_persisted
      expect(invoice.status).to eq("issued")
    end

    it "leaves a sibling commission on the same anchor payable" do
      first  = manual_commission
      other  = create(:provider_profile)
      second = Commerce::ManualCommissionEntry.new(
        provider: other,
        amount: Money.new(6_150_00, "PHP"),
        earned_on: Date.current - 30
      ).call

      described_class.new(commission: first).call

      expect(second.reload.status).to eq("pending")
      expect(second.invoice_id).to eq(first.invoice_id)
    end
  end
end
