# frozen_string_literal: true

module Calendar
  class Schedule < ApplicationRecord
    audited

    # TODO: needs a cron to update the schedule status from upcoming to occured
    enum :status,
      {upcoming: 0, active: 1, cancelled: 2, occured: 3},
      prefix: true

    enum :occurrence,
      {recurring: 0, once: 1},
      prefix: true

    belongs_to :owner, polymorphic: true

    validates :rrule, presence: true

    before_save :set_occurrence
    before_save :set_status
    before_save :set_date_range, if: -> { icecube.terminating? }

    scope :on, ->(datetime) { where(arel_table[:starts_at].gteq(datetime)).or(occurrence_recurring) }
    scope :blocking, -> { where(status: %i[upcoming active]) }

    def to_s
      icecube.to_s
    end

    def upcoming_date
      icecube.next_occurrence(Time.zone.now)&.to_date
    end

    def icecube
      @icecube ||= IceCube::Schedule.from_ical(rrule)
    end

    private

    def set_date_range
      self.starts_at = icecube.first
      self.ends_at   = icecube.last
      # self.starts_at = icecube.start_time.beginning_of_day
      # self.ends_at = icecube.end_time || starts_at.end_of_day
    end

    def set_occurrence
      self.occurrence = icecube.terminating? ? :once : :recurring
    end

    def set_status
      self.status = :upcoming if upcoming_date&.future?
      self.status = :occured if upcoming_date.nil?
    end
  end
end
