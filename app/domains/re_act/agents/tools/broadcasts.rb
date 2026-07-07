# frozen_string_literal: true

module ReAct
  module Tools
    # Shared with Assistant::Broadcaster (app/domains/assistant/services/broadcaster.rb)
    # — both agent stacks accumulate into the same CurrentAttributes buffer, so one
    # Assistant::Broadcaster.push (ReAct::AgentRunJob#perform) flushes writes from
    # either stack to the live UI (ChatChannel/ActionCable, not Turbo Streams).
    module Broadcasts
      def broadcast_customer(customer)
        return if customer.in?(Assistant::Broadcaster.customers)

        Assistant::Broadcaster.customers << customer
      end

      def broadcast_provider(provider)
        return if provider.in?(Assistant::Broadcaster.providers)

        Assistant::Broadcaster.providers << provider
      end

      def broadcast_session(event)
        return if event.in?(Assistant::Broadcaster.sessions)

        Assistant::Broadcaster.sessions << event
      end

      def broadcast_order(order)
        return if order.in?(Assistant::Broadcaster.orders)

        Assistant::Broadcaster.orders << order
      end
    end
  end
end
