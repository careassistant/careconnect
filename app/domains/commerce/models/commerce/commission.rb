# frozen_string_literal: true

module Commerce
  class Commission < ApplicationRecord
    include InvoiceIssuance
    issue_invoice_to :recipient, line_items: ->(commission) { [commission] }

    enum :status,
      {
        pending: "pending",
        approved: "approved",
        partially_paid: "partially_paid",
        paid: "paid",
        cancelled: "cancelled"
      }
    enum :direction,
      {
        debit: "debit",
        credit: "credit"
      }
    belongs_to :recipient, polymorphic: true # Customer / Provider
    belongs_to :invoice, class_name: "Commerce::Invoice" # source inbound invoice

    has_many :commission_payouts, class_name: "Commerce::CommissionPayout"
    has_many :payout_invoices, through: :commission_payouts, class_name: "Commerce::Invoice", source: :invoice

    # commission_rate   :decimal  — snapshotted
    # commission_amount :decimal
    # status            :string   — pending / approved / paid
    # paid_at           :datetime

    audited
    monetize :base_amount_cents
    monetize :commission_amount_cents
    monetize :tip_amount_cents

    def signed_amount
      debit? ? commission_amount : -commission_amount
    end

    def total_payout_amount
      commission_amount + tip_amount
    end

    def paid_amount
      commission_payouts.sum(:amount_cents).then { |cents| Money.new(cents, commission_amount.currency) }
    end

    def remaining_amount
      total_payout_amount - paid_amount
    end

    def percentage_display
      "#{commission_rate.to_i}%"
    end

    def commission_percentage
      commission_rate / 100.0
    end

    def invoice_kind
      :commission
    end

    def recalculate_payment_status!
      new_status = if remaining_amount.zero?
                     :paid
                   elsif paid_amount.positive?
                     :partially_paid
                   else
                     :pending
                   end
      update!(status: new_status)
    end

    def self.generate_from(invoice)
      direction = invoice.inbound? ? :debit : :credit
      orders_for(invoice).each do |order|
        next if order.attendant.blank?

        commission_data = calculate_commission_for(order, invoice, direction: direction)
        next if commission_data.blank?

        create!(commission_data)
      end
    end

    def self.orders_for(invoice)
      if invoice.inbound?
        invoice.orders
      else
        # Outbound refund invoices reference the original orders via invoice_items
        invoice.invoice_items
          .where(reference_type: "Commerce::Order")
          .filter_map(&:reference)
          .uniq
      end
    end

    def self.calculate_commission_for(order, invoice, direction: :debit)
      commission_amount = Money.new(0, invoice.total.currency)
      base_amount       = Money.new(0, invoice.total.currency)
      tip_amount        = Money.new(0, invoice.total.currency)
      modifier          = order.attendant.try(:commission_modifier).to_i

      order.line_items.each do |item|
        amounts           = accumulate_item_amounts(item, modifier, base_amount, commission_amount, tip_amount)
        base_amount       = amounts[:base_amount]
        commission_amount = amounts[:commission_amount]
        tip_amount        = amounts[:tip_amount]
      end

      return nil if base_amount.zero? && tip_amount.zero?

      effective_rate = base_amount.zero? ? 0 : ((commission_amount / base_amount) * 100).to_i

      {
        recipient: order.attendant,
        invoice: invoice,
        base_amount: base_amount,
        commission_rate: effective_rate,
        commission_amount: commission_amount,
        tip_amount: tip_amount,
        status: :pending,
        direction: direction
      }
    end

    def self.accumulate_item_amounts(item, modifier, base_amount, commission_amount, tip_amount)
      if item.core_kind? && item.catalog_item.present?
        effective_rate = (item.catalog_item.commission_rate + modifier).clamp(0, 100)
        computed       = item.amount * (effective_rate / 100.0)
        capped         = [computed, item.catalog_item.max_commission_amount].min

        {
          base_amount: base_amount + item.amount,
          commission_amount: commission_amount + capped,
          tip_amount: tip_amount
        }
      elsif item.tip?
        {
          base_amount: base_amount,
          commission_amount: commission_amount,
          tip_amount: tip_amount + item.amount
        }
      else
        {
          base_amount: base_amount,
          commission_amount: commission_amount,
          tip_amount: tip_amount
        }
      end
    end
  end
end
