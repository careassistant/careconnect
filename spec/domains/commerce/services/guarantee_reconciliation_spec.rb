# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::GuaranteeReconciliation do
  let(:date) { Date.current }

  def roster!(provider)
    Calendar::WorkingHour.create!(owner: provider, wday: date.wday, opening: 9, closing: 17)
  end

  # Creates a paid debit commission dated today for `provider`. The factory
  # auto-builds a throwaway source invoice (invoice_id is NOT NULL); only the
  # recipient + amount matter to day_earnings, which queries by recipient.
  def earn!(provider, cents)
    create(:commerce_commission, recipient: provider, direction: :debit, commission_amount_cents: cents)
  end

  def guarantee_for(provider)
    Commerce::Commission.where(recipient: provider, guarantee: true).first
  end

  describe ".call" do
    it "tops up an on-time rostered provider below their minimum" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      earn!(provider, 200_00)

      described_class.call(date: date)

      guarantee = guarantee_for(provider)
      expect(guarantee).to be_present
      expect(guarantee.commission_amount).to eq(Money.new(300_00, "PHP"))
      expect(guarantee.direction).to eq("debit")
      expect(guarantee.status).to eq("pending")
    end

    it "tops up a rostered, on-time provider with zero orders to the full minimum" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)

      described_class.call(date: date)

      expect(guarantee_for(provider)&.commission_amount).to eq(Money.new(500_00, "PHP"))
    end

    it "does not top up when earnings meet the minimum" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      earn!(provider, 600_00)

      described_class.call(date: date)

      expect(guarantee_for(provider)).to be_nil
    end

    it "skips providers flagged late" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      earn!(provider, 100_00)
      Calendar::Event.mark_late!(provider: provider, date: date)

      described_class.call(date: date)

      expect(guarantee_for(provider)).to be_nil
    end

    it "ignores providers who are not rostered" do
      provider = create(:provider_profile, :without_default_working_hours, daily_guarantee_minimum_cents: 500_00)

      described_class.call(date: date)

      expect(guarantee_for(provider)).to be_nil
    end

    it "tops up a provider rostered only via a scheduled calendar event" do
      provider  = create(:provider_profile, :without_default_working_hours, daily_guarantee_minimum_cents: 500_00)
      event     = Calendar::Event.new(
        owner: provider,
        title: "Booking",
        status: :upcoming, # explicit so the row isn't NULL-status (time-of-day independent)
        starts_at: date.in_time_zone.beginning_of_day + 9.hours,
        ends_at: date.in_time_zone.beginning_of_day + 10.hours,
        list_date: date
      )
      event.save!(context: :create_overlapping_event)

      described_class.call(date: date)

      expect(guarantee_for(provider)&.commission_amount).to eq(Money.new(500_00, "PHP"))
    end

    it "excludes tips and credit commissions from the earnings sum" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      create(
        :commerce_commission,
        recipient: provider,
        direction: :debit,
        commission_amount_cents: 300_00,
        tip_amount_cents: 1_000_00
      )
      create(:commerce_commission, :credit, recipient: provider, commission_amount_cents: 999_00)

      described_class.call(date: date)

      expect(guarantee_for(provider).commission_amount).to eq(Money.new(200_00, "PHP"))
    end

    it "skips providers marked unavailable that day" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      create(:commerce_commission, recipient: provider, direction: :debit, commission_amount_cents: 100_00)
      Calendar::Schedule.mark_unavailable!(provider: provider, reason: :sick, date: date)

      described_class.call(date: date)

      expect(Commerce::Commission.where(recipient: provider, guarantee: true)).to be_empty
    end

    it "is idempotent — re-running updates the unpaid guarantee instead of duplicating" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      earn!(provider, 100_00)

      described_class.call(date: date)
      first = guarantee_for(provider)

      earn!(provider, 250_00)
      described_class.call(date: date)

      expect(Commerce::Commission.where(recipient: provider, guarantee: true).count).to eq(1)
      expect(first.reload.commission_amount).to eq(Money.new(150_00, "PHP"))
    end

    it "excludes manual commission entries from the earnings sum" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      earn!(provider, 100_00)
      Commerce::ManualCommissionEntry.new(
        provider: provider,
        amount: Money.new(18_400_00, "PHP"),
        earned_on: Date.current - 30
      ).call

      described_class.call(date: date)

      expect(guarantee_for(provider)&.commission_amount).to eq(Money.new(400_00, "PHP"))
    end
  end
end
