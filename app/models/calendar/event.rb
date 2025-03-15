# frozen_string_literal: true

module Calendar
  class Event < ApplicationRecord
    include VectorEmbedding
    include Hashid::Rails

    hashid_config min_hash_length: 3, alphabet: CODE_CHARSET

    to_string :event_id,
      :title,
      :organizer,
      :start_date,
      :start_time,
      :description,
      :participants,
      name: :event # NOTE: method created to_string_event

    embedding_attributes(
      :event_id,
      :title,
      :organizer,
      :start_date,
      :start_time,
      :description,
      :participants
    )

    enum :status,
      {upcoming: 0, cancelled: 1, occured: 2},
      prefix: true

    belongs_to :owner, polymorphic: true
    has_many :attendees

    scope :on, ->(datetime) { where(arel_table[:starts_at].gteq(datetime)) }
    scope :ascending_event, -> { order(starts_at: :asc) }

    validates :starts_at, presence: true
    validates :ends_at, presence: true, comparison: {greater_than: :starts_at, less_than: :starts_at_end_of_day}
    validates :duration, presence: {unless: :ends_at?}
    validate :verify_schedule_availability, unless: -> { validation_context == :create_overlapping_event }

    attribute :duration, type: :integer # seconds

    attr_accessor :guests

    after_initialize do
      if new_record?
        self.duration ||= 1.hour.to_i
      else
        self.duration = (ends_at - starts_at).to_i
      end
    end

    before_validation do
      self.ends_at ||= starts_at + duration

      primay_guest = Array(guests).first
      if new_record? && primay_guest.present?
        self.title       ||= primay_guest.full_name
        self.description ||= primay_guest.full_name if title?
      end
    end

    before_save do
      self.status = :upcoming if starts_at.future?
      self.status = :occurred if ends_at.past?
    end

    after_save do
      # NOTE: only create attendees on new record
      Array(guests).compact.each { |guest| attendees.create(participant: guest) } if id_changed?
    end

    def date
      starts_at.to_date
    end

    def wday_sym
      WDAY.key(date.wday)
    end

    def hours(format: "%H:%M")
      # format: %-l%P => 9am
      {starting_hour.strftime(format: format) => ending_hour.strftime(format: format)}
    end

    def starting_hour
      starts_at.hour.hour
    end

    def ending_hour
      ends_at.hour.hour
    end

    def starts_at_end_of_day
      starts_at.end_of_day
    end

    def for(guests)
      tap { self.guests = guests }
    end

    def with_details(title:, description:)
      tap do
        self.title       = title
        self.description = description
      end
    end

    def verify_schedule_availability
      errors.add(:starts_at, :blocked) if owner.events.blocked?(starts_at)
      errors.add(:ends_at, :blocked) if owner.events.blocked?(ends_at)
    end

    def event_id
      to_param
    end

    def organizer
      owner.full_name
    end

    def participants
      attendees.map(&:full_name).to_sentence
    end

    def start_date
      I18n.l(starts_at, format: :date)
    end

    def start_time
      I18n.l(starts_at, format: :time_12hour)
    end
  end
end
