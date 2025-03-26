# frozen_string_literal: true

module WorkingHourSchedule
  extend ActiveSupport::Concern

  include FeatureFlags

  included do
    has_many :schedules, class_name: "Calendar::Schedule", as: :owner

    has_many :events, class_name: "Calendar::Event", as: :owner do
      def blocked?(...)
        booked(...).success?
      end

      def booked(datetime)
        owner = proxy_association.owner

        BlockedSchedule.new(
          calendar_events: all.browse,
          max_future_date: owner.feature_flags.max_future_date,
          timezone: owner.timezone
        ).call(datetime)
      end

      def booked_slot_availability(...)
        owner = proxy_association.owner

        case booked(...)
        in Success[:max_future_date]
          Failure([:limit_max_future_date])

        in Success[:busy_calendar_event, datetime, booked_events_count, booked_event] if booked_event.slot?
          owner.working_hours.slot_availability(datetime, booked_events_count)

        in Success[:busy_calendar_event, _, _, booked_event] unless booked_event.slot?
          Failure([:blocked_whole_day])

        in Failure[_, datetime]
          owner.working_hours.slot_availability(datetime, 0)

        end
      end

      def queue
        owner = proxy_association.owner

        _, datetime = AvailableSchedule.new(
          working_hours: owner.working_hours,
          timezone: owner.timezone,
          holidays: owner.schedules.on(Time.zone.now.beginning_of_day).map(&:upcoming_date)
        ).eval do
          WorkingHours.advance_to_working_time(Time.zone.now)
        end

        book(datetime)
      end

      def list(datetime: nil, attendee: nil)
        owner = proxy_association.owner

        _, now = AvailableSchedule.new(
          working_hours: owner.working_hours,
          timezone: owner.timezone,
          holidays: owner.schedules.on(Time.zone.now.beginning_of_day).map(&:upcoming_date)
        ).eval do
          WorkingHours.advance_to_working_time(Time.zone.now)
        end

        where(list_date: (datetime || now).to_date)
          .where.not(working_hour_id: nil, position: nil)
          .order(position: :asc)
      end

      def book(datetime, duration: 1.hour.to_i)
        build(starts_at: datetime, duration: duration)
      end
    end

    has_many :working_hours, class_name: "Calendar::WorkingHour", as: :owner do
      def available?(datetime)
        availability(datetime).success?
      end

      def availability(datetime)
        owner = proxy_association.owner

        AvailableSchedule.new(
          working_hours: all,
          timezone: owner.timezone,
          holidays: owner.schedules.on(datetime.beginning_of_day).map(&:upcoming_date)
        ).call(datetime)
      end

      def slot_availability(datetime, booked_events_count)
        availability_result = availability(datetime)
        return availability_result if availability_result.failure?

        working_hour = availability_result.value!.last

        if working_hour.present? && (working_hour.slots <= booked_events_count)
          Failure([:scheduled_slot_limit, datetime, working_hour])
        else
          Success([:scheduled_slot_available, datetime, working_hour])
        end
      end

      def setup_default_working_hours
        owner = proxy_association.owner
        proxy_association.reflection.klass.set_default_for(owner)
      end
    end
  end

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
          events_by_range.fetch(range_key)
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

      event_days.map do |wday, ranges|
        time_ranges = ranges.compact
        time_ranges = merge_ranges(time_ranges) if time_ranges.many?
        [
          wday,
          time_ranges.to_h { |r| [r.begin.strftime("%H:%M"), r.end.strftime("%H:%M")] }
        ]
      end.to_h
    end

    def merge_ranges(ranges)
      MultiRange.new(ranges).merge_overlaps.ranges
    end
  end

  class AvailableSchedule < ApplicationBase
    option :working_hours
    option :holidays
    option :timezone

    def call(datetime)
      whour_records, in_working_hours = eval(wday: datetime.wday) { datetime.in_working_hours? }
      return Failure([:schedule_not_available, datetime]) unless in_working_hours

      working_hour = whour_records.find { |wh| wh.to_range.cover?(datetime.hour.hour) }
      Success([:schedule_available, datetime, working_hour])
    end

    def eval(wday: Time.zone.now.wday, &)
      whour_records = query_opening_hours(wday: wday)
      opening_hours = whour_records.any? ? config(whour_records) : WorkingHours::Config.working_hours
      [
        whour_records,
        WorkingHours::Config.with_config(
          working_hours: opening_hours,
          holidays: holidays,
          time_zone: timezone,
          &
        )
      ]
    end

    def query_opening_hours(wday: Time.zone.now.wday)
      working_hours.where(wday: wday)
    end

    def config(opening_hours)
      opening_hours.group_by(&:wday_sym).to_h do |wday, working_hour_records|
        [
          wday,
          working_hour_records.map(&:hours).inject(&:merge)
        ]
      end
    end
  end
end
