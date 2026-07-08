# frozen_string_literal: true

module ReAct
  module Tools
    class ListQueue < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "list_queue"

      def description
        "List every customer currently waiting in today's walk-in queue, with wait times. " \
          "Use for \"who's waiting\" / queue-status questions — not for one customer's own session."
      end

      def schema = {}

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:)
        events = Calendar::Event.status_upcoming.order(:starts_at).to_a

        Success(
          {
            queue: events.map { |event| payload(event) },
            total_waiting: events.size
          }
        )
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def payload(event)
        {
          session_code: event.hashid,
          customer_code: event.customer_code,
          customer_name: event.customer_full_name,
          provider_code: event.pro_code,
          provider_name: event.pro_full_name,
          waiting_minutes: waiting_minutes_for(event),
          service: event.service
        }
      end

      def waiting_minutes_for(event)
        return nil unless event.starts_at

        ((Time.current - event.starts_at) / 60).to_i
      end
    end
  end
end
