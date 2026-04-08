# frozen_string_literal: true

module Assistant
  class SendOrdersTodayJob < BaseJob
    def perform(filter_order_ids = [])
      broadcast_to(
        current_tenant,
        orders_today(filter_order_ids)
      )
    end

    def orders_today(...)
      Jbuilder.new do |json|
        json.orders query_orders_today(...) do |order|
          json.id order.hashid
          json.extract!(order, :receipt_number, :status, :total, :created_at, :completed_at, :cancelled_at)
          json.customer(order.customer.to_string_hash_ai)
          json.attendant(order.attendant.to_string_hash_ai)
          json.line_items order.line_items do |item|
            json.id item.hashid
            json.extract!(item, :description, :kind, :direction, :amount_type, :unit_qty, :amount)
            json.percentage_display item.percentage_display
          end
        end
      end.attributes!.with_indifferent_access
    end

    def query_orders_today(filter_orders_ids)
      query = Commerce::Order.today.or(Commerce::Order.active)
      filter_orders_ids.any? ? query.where(id: filter_orders_ids) : query
    end
  end
end
