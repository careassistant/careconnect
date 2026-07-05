# frozen_string_literal: true

module WorkingHourSchedule
  extend ActiveSupport::Concern

  include FeatureFlags
  include ScheduleAvailability

  # rubocop:disable Metrics/BlockLength
  included do
    has_many :schedules, class_name: "Calendar::Schedule", as: :owner, dependent: :destroy

    has_many :events, class_name: "Calendar::Event", as: :owner, dependent: :destroy do
      def blocked?(...)
        booked(...).success?
      end

      def booked(datetime, exclude: nil)
        owner = proxy_association.owner

        BlockedSchedule.new(
          calendar_events: all.browse,
          max_future_date: owner.feature_flags.max_future_date,
          timezone: owner.timezone
        ).call(datetime, exclude: exclude)
      end

      def booked_slot_availability(...)
        owner = proxy_association.owner

        case booked(...)
        in Success[:max_future_date, _datetime]
          Failure([:limit_max_future_date])

        in Success[:busy_calendar_event, datetime, count, events] if events.map(&:slot?).any?
          owner.working_hours.slot_availability(datetime, count)

        in Success[:busy_calendar_event, _, _, booked_events] unless booked_events.map(&:slot?).any?
          Failure([:blocked_whole_day])

        in Failure[_, datetime]
          owner.working_hours.slot_availability(datetime, 0)

        end
      end

      # INFO: queueing happens today only
      def queue
        owner = proxy_association.owner
        now   = Time.zone.now

        _, datetime = AvailableSchedule.new(
          working_hours: owner.working_hours,
          timezone: owner.timezone,
          holidays: owner.schedules.on(Time.zone.now.beginning_of_day).map(&:upcoming_date)
        ).eval(wday: now.wday) do
          WorkingHours.advance_to_working_time(Time.zone.now)
        end

        book(datetime || now)
      end

      def list(datetime: Time.zone.now, customer: nil)
        owner = proxy_association.owner

        if datetime.blank?
          today_only = Time.zone.now.wday
          _, now     = AvailableSchedule.new(
            working_hours: owner.working_hours,
            timezone: owner.timezone,
            holidays: owner.schedules.on(Time.zone.now.beginning_of_day).map(&:upcoming_date)
          ).eval(wday: today_only) do
            WorkingHours.advance_to_working_time(Time.zone.now)
          end
        end

        events = customer.present? ? where(customer: customer) : all

        events.where(list_date: (datetime || now).to_date)
          .where.not(working_hour_id: nil)
          .where.not(position: nil)
          .order(position: :asc)
      end

      def book(datetime, duration: 1.hour.to_i)
        build(starts_at: datetime, duration: duration)
      end

      def in_progress_event
        status_in_session.first
      end
    end

    has_many :working_hours, class_name: "Calendar::WorkingHour", as: :owner, dependent: :destroy do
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
        proxy_association.reflection.klass.default_for(owner)
      end
    end

    with_options if: -> { validation_context == :setup_default_working_hours } do
      before_validation :setup_default_working_hours
    end

    after_commit :setup_default_working_hours!, if: :setup_default_working_hours?

    private

    def setup_default_working_hours
      @setup_default_working_hours = true
    end

    def setup_default_working_hours?
      @setup_default_working_hours
    end

    def setup_default_working_hours!
      working_hours.setup_default_working_hours
    end
  end
  # rubocop:enable Metrics/BlockLength
end
