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

  def manual_commission(amount_cents:)
    Commerce::ManualCommissionEntry.new(
      provider: provider,
      amount: Money.new(amount_cents, "PHP"),
      earned_on: Date.current - 30
    ).call
  end

  describe "manual commission entries" do
    it "pays out a manual commission through the untouched dispatch path" do
      commission = manual_commission(amount_cents: 18_400_00)

      invoice = described_class.new(
        provider: provider,
        amount: Money.new(18_400_00, "PHP")
      ).call

      expect(invoice.direction).to eq("outbound")
      expect(invoice.recipient).to eq(provider)
      expect(commission.reload.status).to eq("paid")
      expect(commission.remaining_amount).to eq(Money.new(0, "PHP"))
    end

    it "pays manual entries first even when an order-derived commission is older" do
      # order_derived is older by created_at, so plain oldest-first would pay it first.
      order_derived = earn!(500_00, created_at: 2.days.ago)
      manual        = manual_commission(amount_cents: 1_000_00)

      described_class.new(provider: provider, amount: money(1_200_00)).call

      expect(manual.reload.status).to eq("paid")
      expect(order_derived.reload.status).to eq("partially_paid")
      expect(order_derived.reload.paid_amount).to eq(money(200_00))
    end

    it "allocates oldest-first among manual entries" do
      newer = manual_commission(amount_cents: 500_00)
      newer.update!(created_at: Time.current)
      older = manual_commission(amount_cents: 500_00)
      older.update!(created_at: 2.days.ago)

      described_class.new(provider: provider, amount: money(700_00)).call

      expect(older.reload.status).to eq("paid")
      expect(newer.reload.status).to eq("partially_paid")
    end

    it "excludes a cancelled manual commission from outstanding" do
      commission = manual_commission(amount_cents: 18_400_00)
      Commerce::ManualCommissionCancellation.new(commission: commission).call

      expect do
        described_class.new(provider: provider, amount: Money.new(100_00, "PHP")).call
      end.to raise_error(described_class::AmountExceedsOutstanding)
    end
  end
end
