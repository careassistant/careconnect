# frozen_string_literal: true

module Commerce
  class CommissionPayout < ApplicationRecord
    audited
    monetize :amount_cents

    belongs_to :commission, class_name: "Commerce::Commission"
    belongs_to :invoice, class_name: "Commerce::Invoice" # outbound invoice

    validates :amount, numericality: {greater_than: 0}
    validate :amount_does_not_exceed_remaining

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
