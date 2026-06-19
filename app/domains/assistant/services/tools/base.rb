# frozen_string_literal: true

module Assistant
  module Tools
    class Base < RubyLLM::Tool
      KEYWORD_PARAM_KINDS = %i[key keyreq keyrest].freeze

      def self.read?             = false
      def self.write?            = false
      def self.trusted?          = false
      def self.cashier_required? = false

      def call(args)
        return {error: :no_cashier} if self.class.cashier_required? && Current.cashier.nil?

        super(sanitize_args(args))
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

      private

      # RubyLLM 1.14.1 skips unknown-keyword validation when #execute declares
      # no keywords (tool.rb:132), then splats the args into a zero-arity method
      # and raises ArgumentError. The LLM sometimes passes a stray `query` to
      # argument-less read tools (list_queue, count_*, orders_summary_today).
      # Drop the extras for those tools so the call succeeds instead of crashing.
      # Tools that declare keywords (or **) are left untouched — the gem validates
      # those itself.
      def sanitize_args(args)
        return args unless args.respond_to?(:to_h)

        signature = method(:execute).parameters
        return args if signature.any? { |kind, _| KEYWORD_PARAM_KINDS.include?(kind) }

        {}
      end
    end
  end
end
