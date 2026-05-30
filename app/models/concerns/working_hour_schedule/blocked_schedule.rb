# frozen_string_literal: true

module WorkingHourSchedule
  class BlockedSchedule < ApplicationBase
    option :calendar_events
    option :max_future_date
    option :timezone

    def call(datetime)
      return Success([:max_future_date, datetime]) if datetime >= max_future_date.beginning_of_day

      all_calendar_events = query_calendar_events(datetime)
      return Failure([:free_calendar_event, datetime]) if all_calendar_events.blank?

      result = WorkingHours::Config.with_config(
        working_hours: config_blocked_hours(all_calendar_events),
        time_zone: timezone
      ) { datetime.in_working_hours? }
      return Failure([:no_calendar_event, datetime]) unless result

      events_by_range = all_calendar_events.index_by(&:to_range)
      range_key       = merge_ranges(events_by_range.keys).first

      Success(
        [
          :busy_calendar_event,
          datetime,
          events_by_range.values.count,
          events_by_range.values.select { |event| range_key.cover?(event.to_range) }
        ]
      )
    end

    def query_calendar_events(datetime)
      calendar_events.on(datetime).max_date(max_future_date)
    end

    def config_blocked_hours(all_calendar_events)
      event_days = Hash.new { |h, k| h[k] = [] }
      all_calendar_events.each do |event|
        event.covered_days.each do |wday|
          event_days[wday] << event.to_range_for(wday)
        end
      end

      event_days.each_with_object({}) do |(wday, ranges), result|
        time_ranges = ranges.compact
        next if time_ranges.empty?
        time_ranges = merge_ranges(time_ranges) if time_ranges.many?
        result[wday] = time_ranges.to_h { |r| [r.begin.strftime("%H:%M"), r.end.strftime("%H:%M")] }
      end
    end

    def merge_ranges(ranges)
      MultiRange.new(ranges).merge_overlaps.ranges
    end
  end
end
