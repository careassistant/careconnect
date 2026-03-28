# frozen_string_literal: true

module Commerce
  class Commission < ApplicationRecord
    include InvoiceIssuance
    # NOTE: Commission reuses InvoiceIssuance to generate outbound payout invoices.
    # line_items lambda returns [commission] itself — Commission quacks like a line item
    # (responds to #invoice_kind, #signed_amount, #description) so it can be fed into Dispatch.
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

    audited
    monetize :base_amount_cents
    monetize :commission_amount_cents
    monetize :tip_amount_cents

    def description
      "Commission #{percentage_display}"
    end

    def signed_amount
      debit? ? commission_amount : -commission_amount
    end

    # NOTE: Total payout includes tips — commission_amount is the percentage-based earning,
    # tip_amount is the full tip passed through to the provider.
    def total_payout_amount
      commission_amount + tip_amount
    end

    # NOTE: Uses SQL sum on the join table for efficiency — avoids loading all payout records.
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

    # NOTE: Duck-typing method — makes Commission act as an invoice line item for InvoiceIssuance::Dispatch.
    # When a payout invoice is generated, commissions are grouped by this kind.
    def invoice_kind
      :commission
    end

    # NOTE: Called by CommissionPayout after_create and by Invoice#settle_commissions!
    # Derives status from actual payment state rather than relying on explicit status transitions.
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

    # NOTE: Entry point for commission generation. Called by Invoice#on_paid after an invoice is fully paid.
    # Creates one commission per order that has an attendant (provider). Orders without attendants are skipped.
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
        # NOTE: Outbound refund invoices don't have direct order associations — trace back through
        # invoice_items that reference orders to find the original orders for credit commissions.
        invoice.invoice_items
          .where(reference_type: "Commerce::Order")
          .filter_map(&:reference)
          .uniq
      end
    end

    # NOTE: Calculates commission for a single order. Iterates all line items, accumulating:
    # - base_amount: sum of core item amounts (services/products with catalog items)
    # - commission_amount: sum of per-item commissions (rate from catalog + provider modifier, capped)
    # - tip_amount: sum of tip items (passed through in full, not subject to commission rate)
    # Returns nil if there's nothing to pay out (no eligible items and no tips).
    def self.calculate_commission_for(order, invoice, direction: :debit)
      commission_amount = Money.new(0, invoice.total.currency)
      base_amount       = Money.new(0, invoice.total.currency)
      tip_amount        = Money.new(0, invoice.total.currency)
      # NOTE: commission_modifier is a per-provider adjustment (e.g. +5 or -10) applied on top of
      # the catalog item's base commission_rate. Allows provider-specific rate overrides.
      modifier          = order.attendant.try(:commission_modifier).to_i

      order.line_items.each do |item|
        amounts           = accumulate_item_amounts(item, modifier, base_amount, commission_amount, tip_amount)
        base_amount       = amounts[:base_amount]
        commission_amount = amounts[:commission_amount]
        tip_amount        = amounts[:tip_amount]
      end

      return nil if base_amount.zero? && tip_amount.zero?

      # NOTE: effective_rate is a weighted average across all items, stored for display/audit purposes.
      # It may differ from any single catalog item's rate when items have different rates.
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
        # NOTE: Rate = catalog base rate + provider modifier, clamped to 0-100%.
        # Commission is then capped at the catalog item's max_commission_amount ceiling.
        # This two-step cap (rate clamp + amount cap) prevents runaway commissions on high-value items.
        effective_rate = (item.catalog_item.commission_rate + modifier).clamp(0, 100)
        computed       = item.amount * (effective_rate / 100.0)
        capped         = [computed, item.catalog_item.max_commission_amount].min

        {
          base_amount: base_amount + item.amount,
          commission_amount: commission_amount + capped,
          tip_amount: tip_amount
        }
      elsif item.tip?
        # NOTE: Tips pass through entirely — they are not subject to commission rate calculation.
        {
          base_amount: base_amount,
          commission_amount: commission_amount,
          tip_amount: tip_amount + item.amount
        }
      else
        # NOTE: Non-core, non-tip items (discount, tax, surcharge, etc.) do not affect commission.
        {
          base_amount: base_amount,
          commission_amount: commission_amount,
          tip_amount: tip_amount
        }
      end
    end
  end
end
