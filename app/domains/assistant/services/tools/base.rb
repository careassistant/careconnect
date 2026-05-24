# frozen_string_literal: true

module Assistant
  module Tools
    class Base < RubyLLM::Tool
      def broadcast_customers(customer)
        Broadcaster.customers << customer
      end

      def broadcast_providers(provider)
        Broadcaster.providers << provider
      end

      def broadcast_sessions(event)
        Broadcaster.sessions << event
      end

      def broadcast_orders(order)
        Broadcaster.providers << order
      end
    end
  end
end
