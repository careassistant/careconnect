# frozen_string_literal: true

module Commerce
  class Payment < ApplicationRecord
    include ToStringAttributes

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

    to_string :chat,
      locale: false,
      attributes: [
        :method,
        :tendered,
        :change,
        :amount
      ]

    audited
    monetize :tendered_cents, allow_nil: true
    monetize :change_cents, allow_nil: true

    # NOTE: monetize validation constrains amount between 0 and the invoice's unpaid balance.
    # This prevents overpayment and enforces that each payment chips away at (or exactly covers)
    # the remaining balance. The :other_than 0 prevents zero-amount payments.
    monetize :amount_cents,
      allow_nil: false,
      numericality: {
        less_than_or_equal_to: :unpaid_amount,
        greater_than_or_equal_to: :refund_amount,
        other_than: 0
      }

    belongs_to :invoice, class_name: "Commerce::Invoice"

    validates :tendered_cents, :change_cents, presence: true, if: :cash?
    validate :tendered_covers_amount, if: :cash?

    # NOTE: after_save (not after_create) so that re-completing a failed payment also triggers sync.
    # Only fires when completed — pending/cancelled/failed payments don't affect invoice status.
    after_save :sync_invoice_payment_status!, if: :completed?
    scope :completed, -> { where(status: :completed) }

    def unpaid_amount
      invoice.total - Money.new(invoice.payments.completed.sum(:amount_cents), amount_currency)
    end

    def refund_amount
      Money.zero(amount_currency)
    end

    def tendered_covers_amount
      return unless tendered_cents && amount_cents

      errors.add(:tendered_cents, "must be >= invoice amount") if tendered_cents < amount_cents
    end

    private

    # NOTE: This is the bridge between Payment and the Invoice → Commission chain.
    # When total payments reach invoice total, it transitions invoice to :paid,
    # which triggers Invoice#on_paid → Commission.generate_from.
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
