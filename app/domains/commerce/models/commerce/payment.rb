# frozen_string_literal: true

module Commerce
  class Payment < ApplicationRecord
    enum :method,
      {
        cash: "cash",
        credit_card: "credit_card",
        gcash: "gcash"
      },
      default: "cash"

    enum :status,
      {
        pending: "pending",
        completed: "completed",
        cancelled: "cancelled",
        failed: "failed"
      },
      default: "pending"

    audited
    monetize :amount_cents,
      allow_nil: false,
      numericality: {
        less_than_or_equal_to: :unpaid_amount,
        greater_than_or_equal_to: :refund_amount,
        other_than: 0
      }

    belongs_to :invoice, class_name: "Commerce::Invoice"

    after_save :sync_invoice_payment_status!, if: :completed?
    scope :completed, -> { where(status: :completed) }

    def unpaid_amount
      invoice.total - Money.new(invoice.payments.completed.sum(:amount_cents), amount_currency)
    end

    def refund_amount
      Money.zero(amount_currency)
    end

    private

    def sync_invoice_payment_status!
      total_paid_cents = invoice.payments.completed.sum(:amount_cents)

      if total_paid_cents >= invoice.total_cents
        invoice.transition_to!(:paid)
      elsif total_paid_cents > 0 && invoice.issued?
        invoice.transition_to!(:partially_paid)
      end
    end
  end
end
