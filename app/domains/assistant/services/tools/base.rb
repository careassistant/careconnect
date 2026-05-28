# frozen_string_literal: true

module Assistant
  module Tools
    class Base < RubyLLM::Tool
      def broadcast_customers(customer)
        return unless customer.in?(Broadcaster.customers)
        Broadcaster.customers << customer
      end

      def broadcast_providers(provider)
        Broadcaster.providers << provider
      end

      def broadcast_sessions(event)
        return unless event.in?(Broadcaster.sessions)
        Broadcaster.sessions << event
      end

      def broadcast_orders(order)
        return unless order.in?(Broadcaster.orders)
        Broadcaster.orders << order
      end
    end
  end
end
