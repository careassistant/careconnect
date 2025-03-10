# frozen_string_literal: true

module Calendar
  class Event < ApplicationRecord

    enum :status, [
      :upcoming,
      :cancelled,
      :occured
    ], prefix: true

    belongs_to :owner, polymorphic: true
    has_many :attendees

    scope :on, ->(datetime) { where(arel_table[:starts_at].gteq(datetime)) }

    validates :starts_at, presence: true
    validates :ends_at, presence: true, comparison: { greater_than: :starts_at, less_than: :starts_at_end_of_day }
    validates :duration, presence: { unless: :ends_at? }
    validate :verify_schedule_availability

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
    end

    before_save do
      self.status = :upcoming if starts_at.future?
      self.status = :occurred if ends_at.past?
    end

    after_save do
      Array(guests).compact.each do |guest|
        attendees.create(participant: guest)
      end
    end

    def date
      starts_at.to_date
    end

    def wday_sym
      WDAY.key(date.wday)
    end

    def hours(format: '%H:%M')
      # format: %-l%P => 9am
      { starting_hour.strftime(format: format) => ending_hour.strftime(format: format) }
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

    def verify_schedule_availability
      errors.add(:starts_at, :blocked) if owner.events.blocked?(starts_at)
      errors.add(:ends_at, :blocked) if owner.events.blocked?(ends_at)
    end
  end
end
