# frozen_string_literal: true

module WorkingHourSchedule
  extend ActiveSupport::Concern

  included do
    has_many :schedules, class_name: "Calendar::Schedule", as: :owner

    has_many :events, class_name: "Calendar::Event", as: :owner do
      def config_working_hours(datetime)
        all.on(datetime).group_by(&:wday_sym).to_h do |wday, event_records|
          [
            wday,
            event_records.map(&:hours).inject(&:merge)
          ]
        end
      end

      def blocked?(datetime)
        owner = proxy_association.owner

        blocked_hours = config_working_hours(datetime)
        return false if blocked_hours.blank?

        WorkingHours::Config.with_config(
          working_hours: blocked_hours,
          time_zone: owner.timezone
        ) { datetime.in_working_hours? }
      end

      def book(datetime, duration: 1.hour.to_i)
        build(starts_at: datetime, duration: duration)
      end
    end

    has_many :working_hours, class_name: "Calendar::WorkingHour", as: :owner do
      def config_working_hours
        all.group_by(&:wday_sym).to_h do |wday, working_hour_records|
          [
            wday,
            working_hour_records.map(&:hours).inject(&:merge)
          ]
        end
      end

      def available?(datetime)
        owner = proxy_association.owner

        opening_hours = config_working_hours
        WorkingHours::Config.with_config(
          working_hours: opening_hours,
          holidays: owner.schedules.on(datetime.beginning_of_day).map(&:upcoming_date),
          time_zone: owner.timezone
        ) { datetime.in_working_hours? }
      end

      def setup_default_working_hours
        owner = proxy_association.owner
        proxy_association.reflection.klass.set_default_for(owner)
      end
    end
  end
end
