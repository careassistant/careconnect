# frozen_string_literal: true

module WorkingHourSchedule
  class AvailableSchedule < ApplicationBase
    option :working_hours
    option :holidays
    option :timezone

    def call(datetime)
      whour_records, in_working_hours = self.eval(wday: datetime.wday) { datetime.in_working_hours? }
      return Failure([:schedule_not_available, datetime]) unless in_working_hours

      working_hour = whour_records.find { |wh| wh.to_range.cover?(datetime.hour.hour) }
      Success([:schedule_available, datetime, working_hour])
    end

    def eval(wday: :all, &)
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

    # Filter in Ruby so a loaded relation (or plain array) is queried once and
    # reused across calls, instead of issuing a WHERE per wday probe.
    def query_opening_hours(wday: :all)
      records = working_hours.to_a
      wday == :all ? records : records.select { |working_hour| working_hour.wday == wday }
    end

    def config(opening_hours)
      opening_hours.group_by(&:wday_sym).transform_values do |working_hour_records|
        working_hour_records.map(&:hours).inject(&:merge)
      end
    end
  end
end
