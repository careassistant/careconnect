# frozen_string_literal: true

module Commerce
  module OrderLineItems
    extend ActiveSupport::Concern

    included do # rubocop:disable Metrics/BlockLength
      validate :line_items_present_for_transition, if: :status_changed?

      # NOTE: These before_save hooks run on the Order, not the OrderItem. They recompute percentage-based
      # adjustments and recalculate order totals whenever the order is saved. Because autosave: true is set
      # on line_items, saving the order also persists any in-memory line_item changes in one transaction.
      before_save :compute_percentage_adjustments
      before_save :recalculate_totals

      # NOTE: around_save tracks whether an order.save! is in flight so that OrderItem#after_save callbacks
      # can detect a re-entrant call and skip. Without this guard, autosave: true would cause the item's
      # after_save to call order.save! again, creating an infinite loop.
      around_save :with_saving_flag

      # NOTE: autosave: true is critical — it means building line_items in memory (order.line_items.build)
      # and then calling order.save! will persist both the order and all new/modified line items atomically.
      # The collection methods (subtotal, total, etc.) use `select` on the in-memory array, not SQL queries,
      # so they reflect unsaved items during the save cycle.
      has_many( # rubocop:disable Metrics/BlockLength
        :line_items,
        -> { order(:created_at, :id) },
        class_name: "Commerce::OrderItem",
        dependent: :destroy,
        inverse_of: :order,
        autosave: true
      ) do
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

        def add_catalog_item(record, unit_qty: 1)
          build(
            kind: record.kind,
            description: record.name,
            unit_price: record.price,
            unit_qty: unit_qty.to_i,
            catalog_item: record
          ).tap(&:compute_amount)
        end

        def destroy_catalog_items(records)
          Array(records).group_by { |r| r.class.name }.each do |type, group|
            where(catalog_item_type: type, catalog_item_id: group.map(&:id)).destroy_all
          end
        end

        def add(item)
          record          = build(kind: item["kind"])
          amount          = item["amount"]
          record.unit_qty = item.fetch("unit_qty", 1)

          if amount["percent"].present?
            apply_percentage_amount(record, item, amount)
          elsif amount["unit_price"].present?
            apply_fixed_amount(record, item, amount)
          end

          record
        end

        private

        # NOTE: Accept either a plain numeric (e.g. 12 for 12%) or a Money object whose
        # fractional value encodes the percentage integer (e.g. Money.new(12)).
        def apply_percentage_amount(record, item, amount)
          raw_percent        = amount["percent"]
          percent_int        = raw_percent.is_a?(Money) ? raw_percent.fractional : raw_percent
          record.amount_type = "percentage"
          record.unit_price  = percent_int.to_f / 100.0
          record.compute_amount
          record.description = item.fetch("description", "#{item["kind"]} #{record.percentage_display}")
        end

        def apply_fixed_amount(record, item, amount)
          raw_price = amount["unit_price"]
          unless raw_price.is_a?(Numeric) || raw_price.is_a?(Money)
            raise ArgumentError, "unit_price must be a number or Money, got #{raw_price.inspect}"
          end

          record.amount_type = "fixed"
          record.unit_price  = raw_price.is_a?(Money) ? raw_price : Money.new(raw_price)
          record.compute_amount
          record.description = item.fetch("description", "#{item["kind"]} #{record.signed_amount}")
        end
      end
    end

    def saving?
      @order_saving || false
    end

    private

    # NOTE: Guard against advancing an order out of draft/cancelled without at least one core item
    # (service or product). Adjustment-only orders (just tax/tip/discount) are not valid for processing.
    def line_items_present_for_transition
      return if draft? || cancelled?
      return if line_items.any?(&:core_kind?)

      errors.add(:line_items, :blank)
    end

    # NOTE: For percentage-based adjustments (e.g. 12% tax), the base_amount must be set before
    # compute_amount runs on each line item. This injects the current subtotal as the base_amount
    # so the percentage calculation in OrderItem#compute_amount has the correct reference value.
    def compute_percentage_adjustments
      line_items.select(&:percentage_adjustment_kind?).each do |li|
        li.base_amount = resolve_base_amount(li)
        li.compute_amount
      end
    end

    def recalculate_totals
      self.subtotal = line_items.subtotal
      self.total    = line_items.total
    end

    # NOTE: Currently all percentage adjustments use the order subtotal as base. The unused _line_item
    # param is a hook for future per-item percentage calculations (e.g. item-specific discount).
    def resolve_base_amount(_line_item)
      line_items.subtotal
    end

    def with_saving_flag
      @order_saving = true
      yield
    ensure
      @order_saving = false
    end
  end
end
