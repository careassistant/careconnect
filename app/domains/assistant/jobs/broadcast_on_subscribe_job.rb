# frozen_string_literal: true

module Assistant
  class BroadcastOnSubscribeJob < BaseJob
    def perform
      broadcast_to(
        current_tenant,
        orders_today(filter_order_ids)
      )

      # Broadcaster.customers <<
      # Broadcaster.providers <<
      # Broadcaster.sessions <<
      # Broadcaster.orders << Commerce.query_orders_today

      Broadcaster.push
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
