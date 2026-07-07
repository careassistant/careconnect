# frozen_string_literal: true

module ReAct
  module Tools
    class FindActiveSession < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "find_active_session"

      def description
        "Return the customer's currently in-progress session, if any — including its " \
          "order_code. Use before finish_session (session_code) or add_item_to_order " \
          "(order_code) to look them up."
      end

      def schema
        {customer_code: {type: :string, description: "Customer code (e.g. CABC1)", required: true}}
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, customer_code:)
        customer = Customer::Record.find_by_hashid(customer_code, skip_invalid: true)
        return Failure[:tool_error, "no customer found for code '#{customer_code}'"] unless customer

        event = Calendar::Event.status_in_session.where(customer:).first
        return Failure[:tool_error, "no active session for customer '#{customer_code}'"] unless event

        order = Commerce::Order.find_by(created_by: event)
        Success(
          {
            session_code: event.hashid,
            order_code: order&.hashid,
            provider_code: event.owner.respond_to?(:code) ? event.owner.code : nil,
            provider_name: event.owner.respond_to?(:full_name) ? event.owner.full_name : nil,
            started_at: event.starts_at.iso8601,
            service_names: order&.line_items&.map(&:description) || []
          }.compact
        )
      end
      # rubocop:enable Lint/UnusedMethodArgument
    end
  end
end
