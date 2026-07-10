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
        slot_availability_context.blocked_schedule.call(datetime, exclude: exclude)
      end

      def booked_slot_availability(datetime, exclude: nil)
        slot_availability_context.call(datetime, exclude: exclude)
      end

      # Interval-conflict check for the record being validated — see
      # WorkingHourSchedule::ScheduleConflicts for the blocking rules.
      def schedule_blocked_for?(event)
        ScheduleConflicts.new(owner: proxy_association.owner, event: event).blocked?
      end

      # Fresh per call: SlotAvailability memoizes day events and working-hour
      # context internally, which must not leak across separate operations.
      def slot_availability_context
        SlotAvailability.new(owner: proxy_association.owner, calendar_events: all.browse)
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

      def setup_default_working_hours
        owner = proxy_association.owner
        proxy_association.reflection.klass.default_for(owner)
      end
    end

    with_options if: -> { validation_context == :setup_default_working_hours } do
      before_validation :setup_default_working_hours
    end

    after_commit :setup_default_working_hours!, if: :setup_default_working_hours?

    # Serializes calendar writes per owner so validation reads can't race a
    # concurrent save into a double booking. Transaction-scoped: released at
    # commit/rollback; must be called inside a transaction (Rails wraps
    # validations inside the save transaction, so a before_validation caller
    # qualifies). Keyed by tenant schema + owner so tenants don't contend.
    def lock_schedule!
      self.class.connection.select_value(
        ActiveRecord::Base.sanitize_sql_array(
          [
            "SELECT pg_advisory_xact_lock(hashtextextended(current_schema() || ?, 0))",
            ":calendar:#{self.class.name}:#{id}"
          ]
        )
      )
    end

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
