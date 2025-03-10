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

    attribute :duration, type: :integer # seconds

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

    def date
      starts_at.to_date
    end

    def wday_sym
      WDAY.key(date.wday)
    end

    def hours
      { starting_hour.strftime => ending_hour.strftime }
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

  end
end
