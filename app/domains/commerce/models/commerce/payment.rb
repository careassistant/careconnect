# frozen_string_literal: true

module Commerce
  class Payment < ApplicationRecord

    enum :method, {
      cash:        "cash",
      credit_card: "credit_card",
      gcash:       "gcash"
    }, default:    "cash"

    enum :status, {
      pending:    "pending",
      completed:  "completed",
      cancelled:  "cancelled",
      failed:     "failed"
    }, default:   "pending"

    audited
    monetize :amount_cents, allow_nil: false,
                            numericality: {
                              less_than_or_equal_to: :order_unpaid_amount,
                              greater_than_or_equal_to: :order_refund_amount,
                              other_than: 0
                            }

    belongs_to :invoice

  end
end
