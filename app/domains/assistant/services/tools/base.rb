# frozen_string_literal: true

module Assistant
  module Tools
    class Base < RubyLLM::Tool
      def self.read?             = false
      def self.write?            = false
      def self.trusted?          = false
      def self.cashier_required? = false

      def call(args)
        return {error: :no_cashier} if self.class.cashier_required? && Current.cashier.nil?

        super
      end

      def broadcast_customers(customer)
        return if customer.in?(Broadcaster.customers)

        Broadcaster.customers << customer
      end

      def broadcast_providers(provider)
        return if provider.in?(Broadcaster.providers)

        Broadcaster.providers << provider
      end

      def broadcast_sessions(event)
        return if event.in?(Broadcaster.sessions)

        Broadcaster.sessions << event
      end

      def broadcast_orders(order)
        return if order.in?(Broadcaster.orders)

        Broadcaster.orders << order
      end

      def find_customer_code(hashid)
        Customer::Record.find_by_hashid(hashid)
      end
    end
  end
end
