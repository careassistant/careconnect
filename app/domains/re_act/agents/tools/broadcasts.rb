# frozen_string_literal: true

module ReAct
  module Tools
    # Accumulate records touched this run into ReAct::Broadcaster, the ReAct
    # stack's own per-turn UI buffer. The host flushes it (ReAct::ChatJob per
    # turn, ReAct::AgentRunJob once at run end) to the live UI via
    # Assistant::ChatChannel/ActionCable — not Turbo Streams.
    module Broadcasts
      def broadcast_customer(customer)
        return if customer.in?(Broadcaster.customers)

        Broadcaster.customers << customer
      end

      def broadcast_provider(provider)
        return if provider.in?(Broadcaster.providers)

        Broadcaster.providers << provider
      end

      def broadcast_session(event)
        return if event.in?(Broadcaster.sessions)

        Broadcaster.sessions << event
      end

      def broadcast_order(order)
        return if order.in?(Broadcaster.orders)

        Broadcaster.orders << order
      end

      def broadcast_booking(event)
        return if event.in?(Broadcaster.bookings)

        Broadcaster.bookings << event
      end
    end
  end
end
