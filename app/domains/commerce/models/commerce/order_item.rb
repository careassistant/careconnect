# frozen_string_literal: true

module Commerce
  class OrderItem < ApplicationRecord
    include ToStringAttributes

    CORE_KINDS       = %w[product service].freeze
    ADJUSTMENT_KINDS = %w[discount surcharge tax tip fee penalty voucher].freeze
    CODE_CHARSET     = "abdefghjklmnqrstuvwxyz123456789"

    # NOTE: Default debit/credit directions per kind. Core items and most adjustments are debits
    # (charges to the customer); only discounts and vouchers are credits (reductions).
    DEFAULT_DIRECTIONS = {
      service: :debit,
      product: :debit,
      tax: :debit,
      surcharge: :debit,
      fee: :debit,
      penalty: :debit,
      tip: :debit,
      discount: :credit,
      voucher: :credit
    }.freeze

    # NOTE: Maps granular order item kinds to coarser invoice item kinds. During invoice generation
    # (InvoiceIssuance::Dispatch), order items are grouped by this mapping — e.g. all tax/surcharge/fee
    # items collapse into a single "charges" invoice item.
    INVOICE_KIND_MAP = {
      "service" => :core,
      "product" => :core,
      "tax" => :charges,
      "surcharge" => :charges,
      "fee" => :charges,
      "penalty" => :charges,
      "tip" => :gratuity,
      "discount" => :deduction,
      "voucher" => :deduction
    }.freeze

    audited
    monetize :base_amount_cents
    monetize :unit_price_cents
    monetize :amount_cents

    to_string :chat,
      locale: false,
      attributes: [
        :hashid,
        :kind,
        :description,
        :catalog_item,
        :unit_qty,
        :unit_price,
        :direction,
        :percentage_display,
        :amount_type,
        :amount
      ]

    enum :kind,
      {
        service: "service",
        product: "product",
        discount: "discount",
        surcharge: "surcharge",
        tax: "tax",
        tip: "tip",
        fee: "fee",
        penalty: "penalty",
        voucher: "voucher"
      },
      default: "service"

    enum :direction,
      {
        credit: "credit",
        debit: "debit"
      }

    enum :amount_type,
      {
        fixed: "fixed",
        percentage: "percentage"
      },
      default: "fixed"

    belongs_to :order, class_name: "Commerce::Order"
    belongs_to :catalog_item, polymorphic: true, optional: true

    # unit_price    :decimal  — for fixed: the amount
    #                           for percentage: the rate e.g. 0.12 for 12%
    # quantity      :integer  — default 1
    # base_amount   :decimal  — for percentage: what to compute against
    #                           e.g. order subtotal, or a specific line item

    validates :description, presence: true
    validates :unit_qty, numericality: {greater_than: 0}
    validate :order_is_modifiable

    before_validation :set_default_direction, on: :create
    before_save :compute_amount

    # NOTE: Keeps the order's denormalized subtotal/total current when an item is saved outside of an
    # order.save! flow. The guard against order.saving? prevents re-entrant saves when autosave: true
    # triggers this callback as part of a parent order.save! call.
    after_save :recalculate_order_totals

    # NOTE: Convention used throughout Commerce — signed_amount encodes direction into the numeric value.
    # Debits are positive (charges to customer), credits are negative (reductions).
    # All totaling logic (subtotal, total, adjustments_total) relies on summing signed_amounts.
    def signed_amount
      debit? ? amount : -amount
    end

    def percentage_display
      "#{(unit_price.to_f * 100).to_i}%" if percentage?
    end

    def core_kind?
      kind.in?(CORE_KINDS)
    end

    def adjustment_kind?
      kind.in?(ADJUSTMENT_KINDS)
    end

    def discount_kind?
      discount? || voucher?
    end

    def percentage_adjustment_kind?
      percentage? && adjustment_kind?
    end

    def invoice_kind
      INVOICE_KIND_MAP.fetch(kind)
    end

    def hashid
      suffix = Hashids.new(created_at.to_f.to_s, 5, CODE_CHARSET).encode(id.to_s)
      [order.hashid, ":", suffix].compact.join
    end

    # NOTE: For fixed items: amount = unit_price * quantity (e.g. $50 x 2 = $100).
    # For percentage items: amount = base_amount * rate (e.g. $100 * 0.12 = $12).
    # base_amount is injected by Order#compute_percentage_adjustments before this runs.
    def compute_amount
      self.amount = if fixed?
                      unit_price * unit_qty
                    else
                      base_amount * unit_price.to_f
                    end
    end

    private

    def recalculate_order_totals
      return if order&.saving?

      order&.save!
    end

    def order_is_modifiable
      return unless order
      return if order.modifiable?

      errors.add(:base, :order_not_modifiable)
    end

    # NOTE: Gotcha — direction_changed? returns true on new records if direction was explicitly set,
    # so this guard correctly skips default assignment when direction is provided by the caller.
    # Without this guard, an explicit direction: :debit on a discount would be overwritten to :credit.
    def set_default_direction
      return if direction_changed?

      self.direction = DEFAULT_DIRECTIONS.fetch(kind.to_sym)
    end
  end
end
