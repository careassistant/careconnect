# frozen_string_literal: true

module WorkingHourSchedule
  module ScheduleAvailability
    extend ActiveSupport::Concern

    module ClassMethods
      def available_on(datetime:)
        start_date, end_date = if datetime.is_a?(Range)
                                 [datetime.begin.beginning_of_day, datetime.end.end_of_day]
                               else
                                 [datetime.beginning_of_day, datetime.end_of_day]
                               end

        record_schedules = Calendar::Schedule.where(owner: all)

        blocking_schedules = record_schedules.blocking
        blocking_in_window = blocking_schedules.where(starts_at: start_date..)
          .or(blocking_schedules.where(ends_at: ..end_date))

        schedule_availability = if blocking_in_window.empty?
                                  all
                                else
                                  where.not(id: blocking_in_window.select(:owner_id))
                                end

        working_hour_schedules = Calendar::WorkingHour.where(owner: all).available_on(datetime: datetime)

        schedule_availability.where(id: working_hour_schedules.select(:owner_id))
      end

      # NOTE: NOT WORKING
      def with_busy_status(idle_only: false, datetime: nil)
        datetime ||= Time.zone.now

        events = Calendar::Event.on(datetime.beginning_of_day)
        events = idle_only ? events.status_upcoming : events.not_done
        events = events.or(Calendar::Event.where(id: nil))

        left_joins(:events)
          .merge(events)
          .select(Calendar::Event.arel_table[:status].as("busy_status"))
          .browse
      end

      def currently_idle
        now = Time.zone.now
        where.not(id: Calendar::Event.where(owner: all).on(now.beginning_of_day).status_in_session.select(:owner_id))
      end
    end
  end
end
