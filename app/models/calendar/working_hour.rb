# frozen_string_literal: true

module Calendar
  class WorkingHour < ApplicationRecord
    include ToStringAttributes
    audited

    belongs_to :owner, polymorphic: true

    has_many :events, dependent: :destroy

    def wday_sym
      WDAY.key(wday)
    end

    def wday_name
      Chronic.parse(wday_sym.to_s).strftime("%A")
    end

    def hours(format: "%H:%M")
      # format: %-l%P => 9am
      {opening.hour.strftime(format: format) => closing.hour.strftime(format: format)}
    end

    def to_range
      opening.hour..closing.hour
    end

    class << self
      def to_string_schedules
        all.group_by(&:wday_name).map do |wday, working_hour_records|
          time_ranges = MultiRange.new(working_hour_records.map(&:to_range)).merge_overlaps.ranges

          [
            wday,
            time_ranges.map do |range|
              [
                range.begin.strftime(format: "%-l%P"),
                range.end.strftime(format: "%-l%P")
              ].join(" to ")
            end.to_sentence
          ].join(": ")
        end.join("\n")
      end

      def available_on(datetime:)
        start_date, end_date = if datetime.is_a?(Range)
                                 [datetime.begin.beginning_of_day, datetime.end.end_of_day]
                               else
                                 [datetime.beginning_of_day, datetime.end_of_day]
                               end

        where(wday: (start_date.to_date..end_date.to_date).map(&:wday))
      end

      def default_for(owner)
        WorkingHours::Config.working_hours.each do |wday, hours|
          hours.each do |range|
            create(
              owner: owner,
              wday: WDAY[wday],
              opening: Chronic.parse(range.first).hour,
              closing: Chronic.parse(range.last).hour,
              timezone: owner.timezone
            )
          end
        end
      end
    end
  end
end
