# frozen_string_literal: true

module ReAct
  module Tools
    class CancelQueuedCustomer < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts

      def name = "cancel_queued_customer"

      def description
        "Remove a customer from today's waiting queue by cancelling their queued session. " \
          "Pass session_code to target a specific queue entry when the customer appears in " \
          "multiple queues; omit to cancel the oldest entry."
      end

      def confirmable? = true

      def schema
        {
          customer_code: {type: :string, description: "Customer code (e.g. CABC1)", required: true},
          session_code: {
            type: :string,
            description: "Queue session code (e.g. Qabc123). Disambiguates when the customer " \
                         "is in more than one queue."
          }
        }
      end

      def preflight(args)
        customer = Customer::Record.find_by_hashid(args["customer_code"], skip_invalid: true)
        return "no customer found for code '#{args["customer_code"]}'" unless customer
        return if queued_event_for(customer, args["session_code"])

        "no queued session found for customer '#{args["customer_code"]}'"
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, customer_code:, session_code: nil)
        customer = Customer::Record.find_by_hashid(customer_code, skip_invalid: true)
        return Failure[:tool_error, "no customer found for code '#{customer_code}'"] unless customer

        event = queued_event_for(customer, session_code)
        return Failure[:tool_error, "no queued session found for customer '#{customer_code}'"] unless event

        event.status_cancelled!
        broadcast_customer(customer)
        broadcast_session(event)
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)

        Success(
          {
            session_code: event.hashid,
            customer_code: customer.code,
            summary: "#{customer.full_name} removed from queue"
          }
        )
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def queued_event_for(customer, session_code)
        scope = Calendar::Event.status_upcoming.where(customer:)
        return scope.order(:starts_at).first if session_code.blank?

        event = Calendar::Event.find_by_hashid(session_code)
        return nil unless event&.status_upcoming? && event.customer == customer

        event
      rescue ActiveRecord::RecordNotFound, Hashids::InputError
        nil
      end
    end
  end
end
