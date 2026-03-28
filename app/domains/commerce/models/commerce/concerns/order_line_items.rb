# frozen_string_literal: true

module Commerce
  module OrderLineItems
    extend ActiveSupport::Concern

    included do # rubocop:disable Metrics/BlockLength
      validate :line_items_present_for_transition, if: :status_changed?

      before_save :compute_percentage_adjustments
      before_save :recalculate_totals

      has_many :line_items,
        class_name: "Commerce::OrderItem",
        dependent: :destroy,
        inverse_of: :order,
        autosave: true do
        def subtotal
          select(&:core_kind?).sum(&:signed_amount)
        end

        def adjustments_total
          select(&:adjustment_kind?).sum(&:signed_amount)
        end

        def total
          subtotal + adjustments_total
        end

        def total_discounts
          select(&:discount_kind?).sum(&:signed_amount)
        end

        def total_taxes
          select(&:tax?).sum(&:signed_amount)
        end

        def total_tips
          select(&:tip?).sum(&:signed_amount)
        end
      end
    end

    private

    def line_items_present_for_transition
      return if draft? || cancelled?
      return if line_items.any?(&:core_kind?)

      errors.add(:line_items, :blank)
    end

    def compute_percentage_adjustments
      line_items.select(&:percentage_adjustment_kind?).each do |li|
        li.base_amount = resolve_base_amount(li)
      end
    end

    def recalculate_totals
      self.subtotal = line_items.subtotal
      self.total    = line_items.total
    end

    def resolve_base_amount(_line_item)
      line_items.subtotal
    end
  end
end
