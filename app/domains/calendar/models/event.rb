# frozen_string_literal: true

module Calendar
  # rubocop:disable Metrics/ClassLength
  class Event < ApplicationRecord
    include VectorEmbedding
    include PublicActivity::Common
    include HashID
    include EventSummarizable

    LATE_MARKER_TITLE = "Late"

    # Events up to this long are "slot" events: stackable bookings governed by
    # WorkingHour#slots capacity. Anything longer is a hard block.
    SLOT_DURATION = 1.hour.freeze

    audited except: %i[embedding]

    acts_as_list scope: [:owner_type, :owner_id, :list_date, :working_hour_id]

    hashid(
      salt: "Booking",
      code_charset: CODE_CHARSET,
      prefix: "Q"
    )

    to_string :event,
      attributes: [
        :event_id,
        :title,
        :schedule,
        :description
      ]

    to_string :queue,
      attributes: [
        :position,
        :queue_id,
        :customer_full_name,
        :customer_code,
        :pro_code,
        :pro_full_name,
        :waiting_since,
        :in_session_since,
        :finished_at,
        :service,
        :session_duration,
        :queue_status,
        :updated_at
      ]

    to_string :chat,
      locale: false,
      attributes: [
        :position,
        :queue_id,
        :customer_full_name,
        :customer_code,
        :pro_code,
        :pro_full_name,
        :waiting_since,
        :in_session_since,
        :finished_at,
        :service,
        :session_duration,
        :queue_status,
        :schedule,
        :updated_at
      ]

    to_string :booking,
      locale: false,
      attributes: [
        :event_id,
        :starts_at,
        :ends_at,
        :status,
        :checkin_at,
        :customer_full_name,
        :pro_full_name,
        :pro_code,
        :service
      ]

    embedding_attributes(
      :event_id,
      :title,
      :organizer,
      :start_date,
      :start_time,
      :description
    )

    enum :status,
      {
        upcoming: 0, # NOTE: queued, checked in
        cancelled: 1,
        occured: 2,
        in_session: 3,
        tentative: 4 # NOTE: scheduled/booked not yet checked in
      },
      prefix: true

    attribute :duration, type: :integer # seconds

    belongs_to :owner, polymorphic: true
    belongs_to :customer, polymorphic: true, optional: true # NOTE: uuid requirement
    belongs_to :working_hour, optional: true

    # NOTE: not sure if we need this
    # has_many :attendees

    validates :starts_at, presence: true
    validates :starts_at, comparison: {less_than_or_equal_to: -> { Time.zone.now.end_of_day }}, on: :queue
    validates :ends_at, presence: true, if: [:status_in_session?]
    validates :ends_at, comparison: {greater_than: :starts_at}, if: -> { starts_at? && ends_at? }
    validates :duration, presence: {unless: :ends_at?}
    validate :verify_schedule_availability,
      unless: lambda {
        [:create_overlapping_event, :queue].include?(validation_context)
      }

    with_options unless: -> { validation_context == :create_overlapping_event } do
      validate :verify_booked_slot_availability, on: [:queue, :book]
    end

    validate :verify_customer_uniqueness, on: [:queue, :book]

    after_initialize do
      if new_record?
        self.duration ||= 1.hour.to_i
      elsif ends_at && starts_at
        self.duration = (ends_at - starts_at).to_i
      end
    end

    # First, so the owner's calendar is locked before any validation reads it.
    # Rails runs validations inside the save transaction, making the
    # check-then-write sequence race-free; a bare valid? outside a transaction
    # skips the lock (it doesn't write, and an xact lock would be a no-op).
    before_validation :lock_owner_schedule

    before_validation do
      computed_ends_at = compute_ends_at
      self.ends_at   ||= computed_ends_at

      self.ends_at = computed_ends_at if computed_ends_at && starts_at_changed? && status_in_session?

      # Direct starts_at/ends_at assignment (e.g. rescheduling) leaves the
      # derived duration stale — refresh it so slot? classifies by the actual span.
      self.duration = (ends_at - starts_at).to_i if ends_at && starts_at && (ends_at_changed? || starts_at_changed?)

      if new_record? && customer.present?
        self.title       ||= customer.full_name
        self.description ||= customer.full_name if title?
      end
    end

    before_save do
      self.list_date ||= starts_at.to_date
      self.status    ||= :upcoming if starts_at.future?
      # self.status      = :occured if (ends_at + 1.day).past?
    end

    def self.enqueue!(customer:, provider:, title: nil, starts_at: Time.zone.now)
      transaction do
        resolved_title = title.presence || Customer.t(:appointment, name: customer.full_name)
        event          = new(customer: customer, owner: provider, starts_at: starts_at)
        event.queue_with_details(title: resolved_title)
        event.save!(context: :queue)
        event
      end
    end

    def self.mark_late!(provider:, date: Date.current)
      day = date.in_time_zone

      event = find_or_initialize_by(owner: provider, title: LATE_MARKER_TITLE, list_date: date)

      event.starts_at ||= day.beginning_of_day
      event.ends_at   ||= day.end_of_day
      event.save!(context: :create_overlapping_event) if event.new_record? || event.changed?
      event
    end

    def self.enqueue_and_start!(customer:, provider:, title:, starts_at: Time.zone.now)
      transaction do
        event = new(customer: customer, owner: provider, starts_at: starts_at)
        event.queue_with_details(title: title)
        event.save!(context: :queue)
        event.status_in_session!
        event
      end
    end

    def self.book!(customer:, provider:, starts_at:, ends_at: nil, title: nil)
      transaction do
        resolved_title = title.presence || Customer.t(:appointment, name: customer.full_name)
        event          = new(
          customer: customer,
          owner: provider,
          starts_at: starts_at,
          ends_at: ends_at,
          status: :tentative
        )
        event.with_details(title: resolved_title)
        event.save!(context: :book)
        event
      end
    end

    scope :on,
      lambda { |datetime|
        where(
          arel_table[:starts_at].gteq(datetime)
            .or(arel_table[:ends_at].lteq(datetime))
        )
      }

    scope :between,
      lambda { |datetime_range|
        where(starts_at: datetime_range).or(where(ends_at: datetime_range))
      }

    # Events that occupy the owner's schedule: everything not_done plus
    # status-less rows (late markers save without a status; enum `!=` predicates
    # exclude NULL), excluding degenerate zero/negative-duration records.
    scope :schedule_blocking,
      lambda {
        where(status: nil).or(not_done)
          .where(arel_table[:ends_at].gt(arel_table[:starts_at]))
      }

    # Strict interval intersection with exclusive endpoints, so back-to-back
    # events do not count as overlapping.
    scope :overlapping,
      lambda { |range_start, range_end|
        where(arel_table[:starts_at].lt(range_end))
          .where(arel_table[:ends_at].gt(range_start))
      }

    scope :late_markers, -> { where(title: LATE_MARKER_TITLE) }
    scope :ascending_event, -> { order(starts_at: :asc) }
    scope :max_date, ->(maxdate) { where(starts_at: ..maxdate).or(where(ends_at: ..maxdate)) }
    scope :not_done, -> { not_status_cancelled.and(not_status_occured) }
    scope :list_today,
      lambda {
        where(list_date: Time.current.to_date)
          .where.not(working_hour_id: nil)
          .where.not(position: nil)
          .order(position: :asc)
      }
    scope :with_statuses, ->(values) { where(status: values.map { |sym| statuses.fetch(sym) }) }

    # Bookings the Booking panel shows: not-yet-arrived tentative bookings,
    # and arrived-but-not-yet-started ones (checked in via CheckInBooking but
    # not yet picked up by SessionAgent). Excludes plain walk-in queue entries
    # (status: :upcoming with no checkin_at — never booked).
    scope :booking_panel,
      lambda {
        status_tentative.or(status_upcoming.where.not(checkin_at: nil))
      }

    def date
      starts_at.to_date
    end

    # Classify by the actual span — the derived duration integer truncates
    # sub-second precision and can go stale on direct timestamp assignment.
    def slot?
      return duration <= SLOT_DURATION if starts_at.blank? || ends_at.blank?

      (ends_at - starts_at) <= SLOT_DURATION
    end

    def covered_days
      (starts_at.to_date..ends_at.to_date).map { |d| WDAY.key(d.wday) }
    end

    def for(customer)
      tap { self.customer = customer }
    end

    def to_range
      (starts_at.to_time..ends_at.to_time)
    end

    def to_range_for(wday)
      return nil if covered_days.exclude?(wday.to_sym)

      if covered_days.one? && starts_at.wday == WDAY[wday.to_sym] && ends_at.wday == WDAY[wday.to_sym]
        range = to_range
        # Sub-minute events truncate to the same "%H:%M" string and break WorkingHours config.
        return nil if range.begin.strftime("%H:%M") >= range.end.strftime("%H:%M")

        return range
      end

      all_day = case WDAY[wday.to_sym]
                when starts_at.wday
                  starts_at..starts_at.end_of_day
                when ends_at.wday
                  ends_at.beginning_of_day..ends_at
                else
                  Chronic.parse(wday, now: starts_at.to_time).all_day
                end

      wday_start = [to_range.begin, all_day.begin].max
      wday_end   = [to_range.end, all_day.end].min

      # Event ends exactly at midnight — zero-duration on this day means no real coverage.
      return nil if wday_start >= wday_end

      wday_start..wday_end
    end

    def queue_with_details(...)
      self.status = :upcoming
      with_details(...)
    end

    def with_details(title:, description: nil)
      tap do
        self.title       = title
        self.description = description
      end
    end

    # Serializes calendar writes per tenant+owner (with_advisory_lock gem,
    # transaction-scoped: released at commit/rollback). Runs on this model's
    # connection — the tenant-switched one holding the save transaction; the
    # owner's own connection can differ (Organization is an Apartment-excluded
    # model pinned to the public schema).
    def lock_owner_schedule
      return if owner.blank?
      return unless self.class.connection.transaction_open?

      self.class.with_advisory_lock!(
        "#{Apartment::Tenant.current}:calendar:#{owner.class.name}:#{owner.id}",
        transaction: true
      ) { nil }
    end

    # Blocking rules live in WorkingHourSchedule::ScheduleConflicts.
    def verify_schedule_availability
      return if status_cancelled? || status_occured?
      return if owner.blank? || starts_at.blank? || ends_at.blank?

      errors.add(:ends_at, :blocked) if owner.events.schedule_blocked_for?(self)
    end

    def verify_booked_slot_availability
      case owner.events.booked_slot_availability(starts_at, exclude: id)
      in Failure[:scheduled_slot_limit, _datetime, working_hour]
        errors.add(
          :starts_at,
          :slot_limit,
          count: working_hour.slots,
          hour_slot: working_hour.hours(format: "%-l%P").to_a.flatten.join(" - ")
        )

      in Failure(*)
        errors.add(:starts_at, :blocked)

      in Success[:scheduled_slot_available, datetime, working_hour]
        if working_hour.blank?
          errors.add(
            :working_hour,
            :unavailable,
            datetime: datetime
          )
        end
        self.working_hour = working_hour
      end
    end

    def verify_customer_uniqueness
      events_not_done = if validation_context == :book
                          self.class.not_done.where(starts_at: starts_at.all_day)
                        else
                          self.class.not_done.on(Time.zone.now.beginning_of_day)
                        end
      events_not_done = events_not_done.where.not(id: id) if persisted? && id?
      if events_not_done.exists?(customer: customer)
        errors.add(
          :customer,
          :already_booked,
          name: customer.name,
          status: queue_status
        )
      end
    end

    def event_id = hashid
    def queue_id = hashid
    def code = hashid

    def organizer
      return nil unless owner.respond_to?(:full_name)

      owner.full_name
    end

    def start_date
      I18n.l(starts_at, format: :date)
    end

    def start_time
      I18n.l(starts_at, format: :time_12hour)
    end

    def schedule
      output = []
      output << I18n.l(starts_at, format: :date)
      output << I18n.l(starts_at, format: :time_12hour)
      output << "-"

      output << I18n.l(ends_at, format: :date) if covered_days.many?
      output << I18n.l(ends_at, format: :time_12hour)

      output.join(" ")
    end

    def queue_status
      self.class.human_attribute_name(["queue", status].join("."))
    end

    def customer_record
      return nil unless customer.respond_to?(:to_string_hash_event)

      customer.to_string_hash_event
    end

    def customer_full_name
      return nil unless customer.respond_to?(:to_string_hash_event)

      customer.full_name
    end

    def customer_code
      return nil unless customer.respond_to?(:to_string_hash_event)

      customer.code
    end

    def waiting_since
      return nil unless status_upcoming?

      # output = []
      # output << I18n.l(starts_at, format: :date) unless starts_at.to_date.today?
      # output << I18n.l(starts_at, format: :time_12hour)
      # output.join(" ")
      created_at.iso8601
    end

    def in_session_since
      return nil if status_upcoming?

      # output = []
      # output << I18n.l(starts_at, format: :date)
      # output << I18n.l(starts_at, format: :time_12hour)
      # output.join(" ")
      starts_at.iso8601
    end

    def finished_at
      return nil unless status_occured?

      output = []
      output << I18n.l(ends_at, format: :date)
      output << I18n.l(ends_at, format: :time_12hour)
      output.join(" ")
    end

    def session_duration
      return nil unless status_occured?

      duration
    end

    def pro_record
      return nil unless owner.respond_to?(:to_string_hash_event)

      owner.to_string_hash_event
    end

    def pro_code
      return nil unless owner.respond_to?(:to_string_hash_event)

      owner.code
    end

    def pro_full_name
      return nil unless owner.respond_to?(:to_string_hash_event)

      owner.full_name
    end

    def service
      title
    end

    def compute_ends_at
      return nil if starts_at.blank? || duration.blank?

      starts_at + duration
    end
  end
  # rubocop:enable Metrics/ClassLength
end
