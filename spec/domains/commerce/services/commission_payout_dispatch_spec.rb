# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::CommissionPayoutDispatch do
  let(:provider) { create(:provider_profile, :without_default_working_hours, name: "Jane Doe") }

  # Creates an unpaid debit commission of `cents` for the provider.
  def earn!(cents, created_at: Time.current)
    create(
      :commerce_commission,
      recipient: provider,
      direction: :debit,
      status: :pending,
      commission_amount_cents: cents,
      tip_amount_cents: 0,
      created_at: created_at
    )
  end

  def money(cents) = Money.new(cents, "PHP")

  describe "#call" do
    it "allocates oldest-first, leaving the last commission partial" do
      old    = earn!(500_00, created_at: 2.days.ago)
      mid    = earn!(500_00, created_at: 1.day.ago)
      recent = earn!(500_00, created_at: Time.current)

      invoice = described_class.new(provider: provider, amount: money(1_200_00)).call

      expect(invoice).to be_paid
      expect(invoice.direction).to eq("outbound")
      expect(old.reload.paid_amount).to eq(money(500_00))
      expect(mid.reload.paid_amount).to eq(money(500_00))
      expect(recent.reload.paid_amount).to eq(money(200_00)) # 1200 - 500 - 500
    end

    it "marks fully-covered commissions paid and partials partially_paid" do
      old    = earn!(500_00, created_at: 2.days.ago)
      recent = earn!(500_00, created_at: Time.current)

      described_class.new(provider: provider, amount: money(700_00)).call

      expect(old.reload.status).to eq("paid")
      expect(recent.reload.status).to eq("partially_paid")
    end

    it "settles all commissions when paying the full outstanding" do
      a = earn!(300_00)
      b = earn!(200_00)

      invoice = described_class.new(provider: provider, amount: money(500_00)).call

      expect(invoice.commission_payouts.count).to eq(2)
      expect(a.reload).to be_paid
      expect(b.reload).to be_paid
      expect(invoice.total).to eq(money(500_00))
    end

    it "raises AmountExceedsOutstanding when amount exceeds the total remaining" do
      earn!(300_00)

      expect do
        described_class.new(provider: provider, amount: money(400_00)).call
      end.to raise_error(described_class::AmountExceedsOutstanding)
    end

    it "raises AmountInvalid for a non-positive amount" do
      earn!(300_00)

      expect do
        described_class.new(provider: provider, amount: money(0)).call
      end.to raise_error(described_class::AmountInvalid)
    end

    it "raises PaymentMethodUnsupported for a non-cash method" do
      earn!(300_00)

      expect do
        described_class.new(provider: provider, amount: money(100_00), payment_method: :card).call
      end.to raise_error(described_class::PaymentMethodUnsupported)
    end

    it "ignores cancelled and credit commissions" do
      create(:commerce_commission, :cancelled, recipient: provider, commission_amount_cents: 900_00)
      create(:commerce_commission, :credit, recipient: provider, commission_amount_cents: 900_00)
      earn!(200_00)

      # only 200 is payable
      expect do
        described_class.new(provider: provider, amount: money(300_00)).call
      end.to raise_error(described_class::AmountExceedsOutstanding)
    end
  end
end
