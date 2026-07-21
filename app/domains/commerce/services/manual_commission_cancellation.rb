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
      validate!
      # NOTE: cancelled_at is written explicitly — Commerce::Commission does not
      # include StampStatusAt, so {status}_at columns are not auto-stamped here.
      commission.update!(status: :cancelled, cancelled_at: Time.current)
      commission
    end

    private

    def validate!
      raise NotManual unless commission.manual?
      raise AlreadyPaid if commission.paid_amount.positive?
    end
  end
end
