# frozen_string_literal: true

module Commerce
  # Cancels a manual commission entry. Corrections are made by cancelling and
  # re-entering rather than by a credit commission, because both payout paths
  # filter `.debit` and would ignore a credit — while both already exclude
  # `status: :cancelled`.
  class ManualCommissionCancellation < ApplicationBase
    NotManual   = Class.new(StandardError)
    AlreadyPaid = Class.new(StandardError)

    option :commission

    def call
      # NOTE: The advisory lock serializes cancellation against a concurrent
      # CommissionPayoutDispatch for the same provider, so the AlreadyPaid guard and the
      # status write are atomic with respect to payout allocation — a payout can never be
      # created against this commission between the guard check and the cancellation.
      # Peer lock lives in CommissionPayoutDispatch#call, keyed identically per provider.
      ApplicationRecord.transaction do
        Commerce::Commission.with_advisory_lock!(
          "#{Apartment::Tenant.current}:provider_payout:#{commission.recipient_id}",
          transaction: true
        ) do
          validate!
          # NOTE: cancelled_at is written explicitly — Commerce::Commission does not
          # include StampStatusAt, so {status}_at columns are not auto-stamped here.
          commission.update!(status: :cancelled, cancelled_at: Time.current)
        end
      end
      commission
    end

    private

    def validate!
      raise NotManual unless commission.manual?
      raise AlreadyPaid if commission.paid_amount.positive?
    end
  end
end
