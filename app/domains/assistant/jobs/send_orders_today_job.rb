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
        json.orders query_orders_today(...).map(&:to_string_hash_chat)
      end.attributes!.with_indifferent_access
    end

    def query_orders_today(filter_orders_ids)
      Commerce.query_orders_today(filter_orders_ids)
    end
  end
end
