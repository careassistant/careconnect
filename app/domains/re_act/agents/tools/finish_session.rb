# frozen_string_literal: true

module ReAct
  module Tools
    class FinishSession < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include SessionHelpers
      include CashierRequired

      def name = "finish_session"
      def description = "Mark an in-progress session as completed and close its order."
      def confirmable? = true

      def schema
        {session_code: {type: :string, description: "Session code (e.g. Qabc123)", required: true}}
      end

      def confirmation_message(args)
        event = find_event(args["session_code"])
        return super unless event

        Calendar::Event.t(:finish_confirmation, customer: event.customer.full_name)
      end

      def preflight(args)
        event = find_event(args["session_code"])
        return "no session found for code '#{args["session_code"]}'" unless event
        return if event.status_in_session?

        "session '#{args["session_code"]}' is #{event.status}, not in session"
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, session_code:)
        event = find_event(session_code)
        return Failure[:tool_error, "no session found for code '#{session_code}'"] unless event
        unless event.status_in_session?
          return Failure[:tool_error, "session '#{session_code}' is #{event.status}, not in session"]
        end

        result = Assistant::SessionOrchestrator.finish!(event:)
        broadcast_customer(result[:customer])
        broadcast_session(result[:event])
        broadcast_provider(result[:provider]) if result[:provider].is_a?(Provider::Profile)
        broadcast_order(result[:order])

        Success(
          {
            session_code: result[:event].hashid,
            order_code: result[:order]&.hashid,
            total_cents: result[:order]&.total_cents,
            summary: "Session #{result[:event].hashid} finished" \
                     "#{result[:order] ? ", order #{result[:order].hashid} closed" : ""}"
          }.compact
        )
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Lint/UnusedMethodArgument
    end
  end
end
