# frozen_string_literal: true

module Commerce
  class Commission < ApplicationRecord
    include InvoiceIssuance
    issue_invoice_to(:recipient)

    belongs_to :recipient, polymorphic: true # Customer / Provider
    belongs_to :invoice, class_name: "Commerce::Invoice"
    belongs_to :order,   class_name: "Commerce::Order"  # reference back

    # commission_rate   :decimal  — snapshotted
    # commission_amount :decimal
    # status            :string   — pending / approved / paid
    # paid_at           :datetime

    enum :status, {
      pending:   "pending",
      approved:  "confirmed",
      paid:      "in_progress",
      completed: "completed",
      cancelled: "cancelled",
      refunded:  "refunded"
    }

    enum :direction, {
      debit:  "debit",
      credit: "credit"
    }

    audited
    monetize :base_amount_cents
    monetize :commission_amount_cents

    def commission_amount
      base_amount * commission_percentage
    end

    def signed_amount
      debit? ? commission_amount : -commission_amount
    end

    def percentage_display
      "#{commission_rate.to_i}%"
    end

    def commission_percentage
      commission_rate / 100.0
    end

    # def self.generate_from(invoice_item)
    #   return unless invoice_item.line_item.service?
    #   return unless invoice_item.provider.present?
    #
    #   create!(
    #     invoice_item:      invoice_item,
    #     invoice:           invoice_item.invoice,
    #     provider:          invoice_item.provider,
    #     service:           invoice_item.purchasable,
    #     commission_rate:   invoice_item.provider.commission_rate,
    #     commission_amount: invoice_item.amount * invoice_item.provider.commission_rate,
    #     status:            :pending
    #   )
    # end
  end
end
