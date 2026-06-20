# frozen_string_literal: true

module Assistant
  module Tools
    class ListQueue < Base
      description "List customers currently waiting in queue with wait times."

      def self.read?  = true
      def self.write? = false

      def execute
        events = queued_events.to_a
        {
          queue: events.map { |e| payload(e) },
          total_waiting: events.size,
          recorded_at: Time.current.iso8601
        }
      end

      private

      # Queue semantics: a customer is "queued" when their event has status
      # :upcoming (per the enum comment in Calendar::Event: "NOTE:queued, checked in").
      # :in_session events are excluded — those customers are being served, not waiting.
      def queued_events
        Calendar::Event.status_upcoming.order(starts_at: :asc)
      end

      def payload(event)
        {
          customer_code: event.customer_code,
          customer_name: event.customer_full_name,
          waiting_minutes: waiting_minutes_for(event),
          service: event.service,
          queued_at: event.starts_at&.iso8601
        }
      end

      def waiting_minutes_for(event)
        return nil unless event.starts_at

        ((Time.current - event.starts_at) / 60).to_i
      end
    end
  end
end
