# frozen_string_literal: true

module WorkingHourSchedule
  # Single home for the "can another slot event fit at this datetime?"
  # decision: busy-cluster lookup + WorkingHour#slots comparison. Memoizes the
  # day's blocking events and the owner's working-hour/holiday context, so
  # multi-probe callers (the validation capacity loop, slot listings) don't
  # re-query per datetime. Instances are short-lived — build one per
  # operation, never cache across writes.
  class SlotAvailability < ApplicationBase
    option :owner
    option :calendar_events, default: proc { owner.events.browse }

    def call(datetime, exclude: nil)
      case blocked_schedule.call(datetime, exclude: exclude)
      in Success[:max_future_date, _datetime]
        Failure([:limit_max_future_date])

      in Success[:busy_calendar_event, busy_datetime, count, events] if events.map(&:slot?).any?
        working_hour_availability(busy_datetime, count)

      in Success[:busy_calendar_event, *] # only non-slot events in the busy cluster
        Failure([:blocked_whole_day])

      in Failure[_, free_datetime]
        working_hour_availability(free_datetime, 0)
      end
    end

    def blocked_schedule
      @blocked_schedule ||= BlockedSchedule.new(
        calendar_events: calendar_events,
        max_future_date: owner.feature_flags.max_future_date,
        timezone: owner.timezone
      )
    end

    private

    def working_hour_availability(datetime, booked_events_count)
      availability_result = available_schedule(datetime).call(datetime)
      return availability_result if availability_result.failure?

      working_hour = availability_result.value!.last
      if working_hour.present? && (working_hour.slots <= booked_events_count)
        Failure([:scheduled_slot_limit, datetime, working_hour])
      else
        Success([:scheduled_slot_available, datetime, working_hour])
      end
    end

    def available_schedule(datetime)
      @available_schedule                   ||= {}
      @available_schedule[datetime.to_date] ||= AvailableSchedule.new(
        working_hours: owner.working_hours,
        timezone: owner.timezone,
        holidays: owner.schedules.on(datetime.beginning_of_day).map(&:upcoming_date)
      )
    end
  end
end
