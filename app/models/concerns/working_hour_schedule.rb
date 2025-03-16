# frozen_string_literal: true

module WorkingHourSchedule
  extend ActiveSupport::Concern

  included do
    has_many :schedules, class_name: "Calendar::Schedule", as: :owner

    has_many :events, class_name: "Calendar::Event", as: :owner do
      def blocked?(datetime)
        owner = proxy_association.owner

        BlockedSchedule.new(
          calendar_events: all.on(datetime).browse,
          timezone: owner.timezone
        ).call(datetime)
      end

      def book(datetime, duration: 1.hour.to_i)
        build(starts_at: datetime, duration: duration)
      end
    end

    has_many :working_hours, class_name: "Calendar::WorkingHour", as: :owner do
      def available?(datetime)
        owner = proxy_association.owner

        AvailableSchedule.new(
          working_hours: all,
          timezone: owner.timezone,
          holidays: owner.schedules.on(datetime.beginning_of_day).map(&:upcoming_date)
        ).call(datetime)
      end

      def setup_default_working_hours
        owner = proxy_association.owner
        proxy_association.reflection.klass.set_default_for(owner)
      end
    end
  end

  class BlockedSchedule < ApplicationBase
    option :calendar_events
    option :timezone

    def call(datetime)
      @datetime = datetime
      return false if blocked_hours.blank?

      WorkingHours::Config.with_config(
        working_hours: blocked_hours,
        time_zone: timezone
      ) { datetime.in_working_hours? }
    end

    def blocked_hours
      event_days = Hash.new { |h, k| h[k] = [] }
      calendar_events.each do |event|
        event.covered_days.each do |wday|
          event_days[wday] << event.to_range_for(wday)
        end
      end

      event_days.map do |wday, ranges|
        time_ranges = ranges.compact
        time_ranges = merge_ranges(time_ranges) if time_ranges.many?
        [wday, time_ranges.to_h { |r| [r.begin.strftime("%H:%M"), r.end.strftime("%H:%M")] }]
      end.to_h
    end

    def merge_ranges(ranges)
      sorted_ranges = ranges.sort_by(&:begin) # Sort by range start
      merged        = []

      sorted_ranges.each do |range|
        if merged.empty? || merged.last.end < range.begin - 1
          merged << range
        else
          merged[-1] = merged.last.begin..[merged.last.end, range.end].max
        end
      end

      merged
    end
  end

  class AvailableSchedule < ApplicationBase
    option :working_hours
    option :holidays
    option :timezone

    def call(datetime)
      WorkingHours::Config.with_config(
        working_hours: opening_hours,
        holidays: holidays,
        time_zone: timezone
      ) { datetime.in_working_hours? }
    end

    def opening_hours
      working_hours.group_by(&:wday_sym).to_h do |wday, working_hour_records|
        [
          wday,
          working_hour_records.map(&:hours).inject(&:merge)
        ]
      end
    end
  end
end
