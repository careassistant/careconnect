# frozen_string_literal: true

module Commerce
  # Computes each rostered, on-time provider's same-day commission earnings and,
  # when below their per-provider daily minimum, creates (or updates) a single
  # "guarantee" debit Commission for the shortfall. Idempotent per provider/day,
  # keyed off a per-day org-billed source invoice. Tips, credit commissions, and
  # manual entries are excluded from the earnings sum.
  class GuaranteeReconciliation
    PROVIDER_TYPE = "Provider::Profile"
    CURRENCY      = "PHP"

    def self.call(date: Date.current)
      new(date: date).call
    end

    attr_reader :date

    def initialize(date:)
      @date = date
    end

    def call
      rostered_providers.find_each { |provider| reconcile(provider) }
    end

    private

    def reconcile(provider)
      return if provider.late_on?(date)
      return if provider.unavailable_on?(date)

      minimum   = provider.daily_guarantee_minimum
      shortfall = minimum - day_earnings(provider)
      return unless shortfall.positive?

      upsert_guarantee(provider, shortfall)
    end

    def rostered_providers
      ids = working_hour_provider_ids | scheduled_provider_ids
      Provider::Profile.where(id: ids)
    end

    def working_hour_provider_ids
      Calendar::WorkingHour
        .where(owner_type: PROVIDER_TYPE, wday: date.wday)
        .distinct.pluck(:owner_id)
    end

    def scheduled_provider_ids
      Calendar::Event
        .where(owner_type: PROVIDER_TYPE, list_date: date)
        .where.not(status: :cancelled)
        .where.not(title: Calendar::Event::LATE_MARKER_TITLE)
        .distinct.pluck(:owner_id)
    end

    def day_earnings(provider)
      cents = Commerce::Commission
        .where(recipient: provider, direction: :debit, guarantee: false, manual: false)
        .where(created_at: date.all_day)
        .sum(:commission_amount_cents)
      Money.new(cents, CURRENCY)
    end

    def upsert_guarantee(provider, shortfall)
      existing = source_invoice.commissions.find_by(recipient: provider, guarantee: true)

      if existing
        return if existing.paid_amount.positive?

        existing.update!(commission_amount: shortfall)
      else
        Commerce::Commission.create!(
          recipient: provider,
          invoice: source_invoice,
          direction: :debit,
          guarantee: true,
          base_amount: Money.new(0, CURRENCY),
          commission_rate: 0,
          commission_amount: shortfall,
          tip_amount: Money.new(0, CURRENCY),
          status: :pending
        )
      end
    end

    def source_invoice
      @source_invoice            ||= Commerce::Invoice.find_or_create_by!(
        direction: :inbound,
        recipient: Organization.current,
        reference: "GUARANTEE-#{date.iso8601}"
      ) { |invoice| invoice.status = :issued }
    end
  end
end
