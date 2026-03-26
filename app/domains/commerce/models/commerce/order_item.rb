# frozen_string_literal: true

module Commerce
  class OrderItem < ApplicationRecord
    CORE_KINDS       = %w[product service].freeze
    ADJUSTMENT_KINDS = %w[discount surcharge tax tip credit fee penalty voucher].freeze

    audited
    monetize :base_amount_cents
    monetize :unit_price_cents
    monetize :amount_cents

    enum kind: {
      service:   "service",
      product:   "product",
      discount:  "discount",
      surcharge: "surcharge",
      tax:       "tax",
      tip:       "tip",
      fee:       "fee",
      penalty:   "penalty",
      voucher:   "voucher"
    }, default:  "service"

    enum direction: {
      credit:   "credit",
      debit:    "debit"
    }, default: "credit"

    enum amount_type: {
      fixed:      "fixed",
      percentage: "percentage"
    }, default:   "fixed"

    belongs_to :order,        class_name: "Commerce::Order"
    belongs_to :catalog_item, polymorphic: true, optional: true

    # unit_price    :decimal  — for fixed: the amount
    #                           for percentage: the rate e.g. 0.12 for 12%
    # quantity      :integer  — default 1
    # base_amount   :decimal  — for percentage: what to compute against
    #                           e.g. order subtotal, or a specific line item

    validates :description, presence: true

    def amount
      if fixed?
        unit_price * unit_qty
      else
        base_amount * unit_price.to_f
      end
    end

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
  end
end
