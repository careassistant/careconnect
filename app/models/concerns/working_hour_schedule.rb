module WorkingHourSchedule
  extend ActiveSupport::Concern

  included do
    has_many :schedules, class_name: 'Calendar::Schedule', as: :owner

    has_many :working_hours, class_name: 'Calendar::WorkingHour', as: :owner do

      def available?(datetime)
        with_config { datetime.in_working_hours? }
      end

      def to_hash
        all.group_by(&:wday_sym).to_h do |wday, working_hour_records|
          [
            wday,
            working_hour_records.map(&:shift_hours).inject(&:merge)
          ]
        end
      end

      def setup_default_working_hours
        owner = proxy_association.owner
        proxy_association.reflection.klass.set_default_for(owner)
      end

      def with_config(&block)
        owner = proxy_association.owner

        WorkingHours::Config.with_config(
          working_hours: to_hash,
          holidays: owner.schedules.map(&:upcoming_date),
          # holiday_hours: { event_date => { booked_start_hour => booked_end_hour} }
          # holiday_hours: owner.events.on(datetime).map(:holiday_hours)
          time_zone: owner.timezone,
          &block
        )
      end
    end
  end
end
