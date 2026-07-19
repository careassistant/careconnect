# frozen_string_literal: true

module Catalog
  class ItemReport
    ALLOWED_DAYS = [7, 30, 90].freeze
    DEFAULT_DAYS = 30

    attr_reader :item, :days

    def initialize(item:, days: DEFAULT_DAYS)
      @item = item
      @days = ALLOWED_DAYS.include?(days.to_i) ? days.to_i : DEFAULT_DAYS
    end

    def call
      items  = order_items.to_a
      orders = items.map(&:order).uniq

      {
        days:,
        orders_count: orders.size,
        revenue_cents: items.sum(&:amount_cents),
        last_ordered_at: orders.map(&:completed_at).max,
        attendant_frequency: attendant_frequency(orders)
      }
    end

    private

    def order_items
      Commerce::OrderItem
        .where(catalog_item: item)
        .joins(:order)
        .merge(Commerce::Order.completed.where(completed_at: days.days.ago..))
        .includes(order: :attendant)
    end

    def attendant_frequency(orders)
      orders
        .group_by { |order| order.attendant&.name || "Unassigned" }
        .map { |name, grouped| {name:, count: grouped.size} }
        .sort_by { |entry| -entry[:count] }
    end
  end
end
