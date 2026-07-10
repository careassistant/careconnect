# frozen_string_literal: true

module WorkingHourSchedule
  class BlockedSchedule < ApplicationBase
    option :calendar_events
    option :max_future_date
    option :timezone

    def call(datetime, exclude: nil)
      return Success([:max_future_date, datetime]) if datetime >= max_future_date.beginning_of_day

      all_calendar_events = query_calendar_events(datetime, exclude: exclude)
      return Failure([:free_calendar_event, datetime]) if all_calendar_events.blank?

      blocked_hours = config_blocked_hours(all_calendar_events)
      # All events were zero/sub-minute and got filtered out — treat as no real coverage.
      return Failure([:free_calendar_event, datetime]) if blocked_hours.empty?

      result = WorkingHours::Config.with_config(
        working_hours: blocked_hours,
        time_zone: timezone
      ) { datetime.in_working_hours? }
      return Failure([:no_calendar_event, datetime]) unless result

      events    = all_calendar_events.to_a
      range_key = covering_range(merge_ranges(events.map(&:to_range).uniq), datetime)
      return Failure([:no_calendar_event, datetime]) if range_key.blank?

      busy = events.select { |event| range_key.cover?(event.to_range) }

      Success([:busy_calendar_event, datetime, busy.count, busy])
    end

    # The in_working_hours? gate is minute-truncated while ranges keep full
    # precision, so an on-the-hour probe can pass the gate yet fall in the
    # sub-minute gap before a range begins — widen begin to the minute rather
    # than falling back to an arbitrary (first) cluster.
    def covering_range(ranges, datetime)
      ranges.find { |range| range.cover?(datetime) } ||
        ranges.find { |range| range.begin.change(sec: 0) <= datetime && datetime < range.end }
    end

    # Events overlapping datetime's specific calendar day — NOT `.on(datetime)`,
    # which only bounds "before/after this instant" and pools capacity across
    # every future date sharing the same weekday+time. Multi-day events (a
    # 3-day block starting yesterday) still match via the range overlap.
    #
    # `exclude:` drops the record being (re-)validated from its own busy-day
    # query — without it, an already-persisted event re-validating itself
    # same-day (e.g. finishing an in-session walk-in, or rescheduling a
    # booking) would see its own prior range as "blocking" and reject itself.
    # Memoized per day+exclude: instances are short-lived (one per operation),
    # and multi-probe callers hit the same day repeatedly.
    def query_calendar_events(datetime, exclude: nil)
      @day_events                              ||= {}
      @day_events[[datetime.to_date, exclude]] ||= begin
        scope = calendar_events.schedule_blocking
          .where(ends_at: datetime.beginning_of_day..)
          .where(starts_at: ..datetime.end_of_day)
          .max_date(max_future_date)
        (exclude ? scope.where.not(id: exclude) : scope).to_a
      end
    end

    def config_blocked_hours(all_calendar_events)
      event_days = Hash.new { |h, k| h[k] = [] }
      all_calendar_events.each do |event|
        event.covered_days.each do |wday|
          event_days[wday] << event.to_range_for(wday)
        end
      end

      event_days.each_with_object({}) do |(wday, ranges), result|
        time_ranges  = ranges.compact
        next if time_ranges.empty?

        time_ranges  = merge_ranges(time_ranges) if time_ranges.many?
        # Discard ranges where truncating to "%H:%M" produces an equal start/end —
        # WorkingHours rejects those as "ends before it starts".
        valid        = time_ranges.reject { |r| r.begin.strftime("%H:%M") >= r.end.strftime("%H:%M") }
        next if valid.empty?

        result[wday] = valid.to_h { |r| [r.begin.strftime("%H:%M"), r.end.strftime("%H:%M")] }
      end
    end

    def merge_ranges(ranges)
      MultiRange.new(ranges).merge_overlaps.ranges
    end
  end
end
