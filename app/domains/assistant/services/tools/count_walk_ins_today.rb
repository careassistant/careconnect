# frozen_string_literal: true

module Assistant
  module Tools
    class CountWalkInsToday < Base
      description "Count walk-in sessions started today. " \
                  "Returns total + hourly breakdown."

      def self.read?  = true
      def self.write? = false

      def execute
        events = sessions_today
        {
          today: events.size,
          hour_breakdown: bucket_by_hour(events),
          recorded_at: Time.current.iso8601
        }
      end

      private

      def sessions_today
        today_range = Time.zone.now.beginning_of_day..Time.zone.now.end_of_day
        Calendar::Event
          .with_statuses([:in_session, :occured])
          .where(starts_at: today_range)
      end

      def bucket_by_hour(events)
        events.each_with_object({}) do |event, acc|
          h        = event.starts_at.hour
          key      = "#{h}-#{h + 1}"
          acc[key] = (acc[key] || 0) + 1
        end
      end
    end
  end
end
