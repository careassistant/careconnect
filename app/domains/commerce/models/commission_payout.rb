# frozen_string_literal: true

module Commerce
  # NOTE: CommissionPayout is a join/allocation record between Commission and an outbound Invoice.
  # A single commission can be paid out across multiple invoices (partial payouts), and a single
  # outbound invoice can settle multiple commissions. This enables flexible payout scheduling
  # (e.g. weekly batch payouts that partially cover accumulated commissions).
  class CommissionPayout < ApplicationRecord
    audited
    monetize :amount_cents

    belongs_to :commission, class_name: "Commerce::Commission"
    belongs_to :invoice, class_name: "Commerce::Invoice" # outbound payout invoice

    validates :amount, numericality: {greater_than: 0}
    # NOTE: Prevents over-allocation — total payouts for a commission cannot exceed its total_payout_amount.
    validate :amount_does_not_exceed_remaining

    # NOTE: Automatically recalculates the parent commission's status (pending/partially_paid/paid)
    # after each payout is created. This keeps commission status in sync without manual intervention.
    after_create :recalculate_commission_status!

    private

    def amount_does_not_exceed_remaining
      return unless commission && amount

      if amount > commission.remaining_amount
        errors.add(:amount, :exceeds_remaining, remaining: commission.remaining_amount)
      end
    end

    def recalculate_commission_status!
      commission.recalculate_payment_status!
    end
  end
end
