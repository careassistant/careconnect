# frozen_string_literal: true

module Assistant
  module ConversationalAgent::Tools
    extend ActiveSupport::Concern

    # TODO:
    # tools that sends summary of customers, providers, bookings and orders
    included do
      tools do
        [
          Summary.new(chat: chat),
          Status.new(chat: chat),
        ]
      end
    end

    class Summary < BaseTool
      description "Summary customers and orders"

      def execute
        <<~SUCCESS
        #{query_orders_today.to_toon}
        #{query_customers_today.to_toon}
        SUCCESS
      end

      def query_customers_today
        { customers: Customer.query_customers_today.map(&:to_string_hash_chat) }
      end

      def query_orders_today
        { orders: Commerce.query_orders_today.map(&:to_string_hash_chat) }
      end
    end

    class Status < BaseTool
      description "Status providers"

      def execute
        <<~SUCCESS
        #{query_providers_today.to_toon}
        SUCCESS
      end

      def query_providers_today
        { providers: Provider.available_today.map(&:to_string_hash_chat) }
      end
    end
  end
end
