# frozen_string_literal: true

module Commerce
  # Records commission a provider earned outside this system, so balances carried
  # over from a previous manual process can be paid out through the normal flow.
  #
  # The commission is anchored to a synthetic inbound invoice billed to the
  # Organization — one per earned_on period — mirroring GuaranteeReconciliation.
  # It is a plain debit commission, so CommissionPayoutDispatch picks it up with
  # no changes to payout math.
  class ManualCommissionEntry < ApplicationBase
    AmountInvalid   = Class.new(StandardError)
    EarnedOnInvalid = Class.new(StandardError)
    TenantMissing   = Class.new(StandardError)

    option :provider
    option :amount # Money
    option :earned_on # Date
    option :note, default: -> {}

    def call
      validate!
      ApplicationRecord.transaction do
        Commerce::Commission.create!(
          recipient: provider,
          invoice: anchor_invoice,
          direction: :debit,
          manual: true,
          guarantee: false,
          base_amount: zero,
          commission_rate: 0,
          commission_amount: amount,
          tip_amount: zero,
          status: :pending,
          note: note,
          earned_on: earned_on
        )
      end
    end

    private

    def validate!
      raise TenantMissing if Organization.current.blank?
      raise AmountInvalid unless amount.positive?
      raise EarnedOnInvalid if earned_on.blank? || earned_on > Date.current
    end

    # NOTE: Class-level advisory lock, not Organization#with_record_lock. Organization is
    # Apartment-excluded and pinned to the public schema, so locking through it would
    # acquire on the wrong connection — the transaction lives on the tenant connection.
    # Same idiom as Calendar::Event#lock_owner_schedule. Keyed per period so entries for
    # different periods never contend.
    def anchor_invoice
      Commerce::Invoice.with_advisory_lock!(
        "#{Apartment::Tenant.current}:manual_commission:#{earned_on.iso8601}",
        transaction: true
      ) do
        Commerce::Invoice.find_or_create_by!(
          direction: :inbound,
          recipient: Organization.current,
          reference: "MANUAL-#{earned_on.iso8601}"
        ) { |invoice| invoice.status = :issued }
      end
    end

    def zero
      Money.new(0, amount.currency)
    end
  end
end
