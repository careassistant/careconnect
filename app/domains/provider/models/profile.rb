# frozen_string_literal: true

module Provider
  class Profile < ApplicationRecord
    include VectorEmbedding
    include PersonalDetails
    include PgSearch
    include WorkingHourSchedule
    include Hashid::Rails
    include HasManyContacts
    include CodeHashids
    include PublicActivity::Common

    audited except: %i[embedding]

    monetize :daily_guarantee_minimum_cents

    enum :status, {active: 0, inactive: 1}, prefix: true

    # Preloadable twins of #availability / #unavailable_on?: batch-read the
    # events/schedules behind those checks so a caller listing many providers
    # avoids one query per row.
    has_many :in_session_events,
      -> { status_in_session },
      class_name: "Calendar::Event",
      as: :owner
    has_many :todays_absences,
      -> { where(title: Calendar::Schedule::ABSENCE_TITLES.values, starts_at: Date.current.all_day) },
      class_name: "Calendar::Schedule",
      as: :owner

    validates :commission_modifier, numericality: {in: 0..40}

    code_hashids_fields(
      :full_name,
      :birth_date,
      prefix: "P"
    )

    pg_search_scope(
      :search_name,
      against: [:name],
      using: {
        tsearch: {
          dictionary: "english",
          tsvector_column: "tsv_name"
        }
      }
    )

    to_string :event,
      attributes: [:hashid, :full_name]

    to_string :queue,
      attributes: [:hashid, :full_name]

    to_string :ai,
      attributes: [
        :hashid,
        :full_name,
        :full_address,
        :msisdn,
        :email,
        :birth_date,
        :created_at,
        :updated_at
      ]

    to_string :chat,
      locale: false,
      attributes: [
        :hashid,
        :name,
        :availability,
        :in_progress_queue
      ]

    scope :search,
      lambda { |query|
        q = query.to_s.strip
        return none if q.empty?

        sql_like = "%#{sanitize_sql_like(q)}%"
        where(code: q).or(where("name ILIKE ?", sql_like))
      }

    alias_method :bookings, :events

    def availability
      bookings.status_in_session.any? ? :busy : :available
    end

    def in_progress_queue
      bookings.in_progress_event
    end

    def features
      Organization.current.features
    end

    # NOTE: NOT WORKING scope .with_busy_status
    def work_state
      return nil unless respond_to?(:busy_status)

      locale = ["work_state", Calendar::Event.statuses.key(busy_status || 0)].compact.join(".")
      self.class.human_attribute_name(locale)
    end

    def full_address
      contacts.address
    end

    def msisdn
      contacts.number
    end

    def email
      contacts.email
    end

    def late_on?(date)
      Calendar::Event.late_markers.exists?(owner: self, list_date: date)
    end

    def unavailable_on?(date)
      schedules
        .where(title: Calendar::Schedule::ABSENCE_TITLES.values)
        .exists?(starts_at: date.all_day)
    end

    def hashid = code
  end
end
