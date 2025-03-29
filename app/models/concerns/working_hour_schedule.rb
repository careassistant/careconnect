# frozen_string_literal: true

module WorkingHourSchedule
  extend ActiveSupport::Concern

  include FeatureFlags
  include ScheduleAvailability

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

        in Success[:busy_calendar_event, datetime, booked_events_count, booked_events] if booked_events.map(&:slot?).any?
          owner.working_hours.slot_availability(datetime, booked_events_count)

        in Success[:busy_calendar_event, _, _, booked_events] unless booked_events.map(&:slot?).any?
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

      def list(datetime: Time.zone.now, customer: nil)
        owner = proxy_association.owner

        if datetime.blank?
          _, now = AvailableSchedule.new(
            working_hours: owner.working_hours,
            timezone: owner.timezone,
            holidays: owner.schedules.on(Time.zone.now.beginning_of_day).map(&:upcoming_date)
          ).eval do
            WorkingHours.advance_to_working_time(Time.zone.now)
          end
        end

        events = customer.present? ? where(customer: customer) : all

        events.where(list_date: (datetime || now).to_date)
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
end
