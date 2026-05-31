# frozen_string_literal: true

module Calendar
  class Schedule < ApplicationRecord
    audited

    # TODO: needs a cron to update the schedule status from upcoming to occured
    ABSENCE_TITLES = {
      absent: "Absent",
      sick: "Sick",
      emergency_leave: "Emergency Leave"
    }.freeze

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

    # Records a single-occurrence absence for the provider on `date`.
    # End-of-day anchor keeps status :active for the whole day — a
    # beginning-of-day occurrence would be past now() later in the day
    # causing set_status to flip it to :occured. Idempotent per owner + title + date.
    def self.mark_unavailable!(provider:, reason:, date: Date.current)
      title  = ABSENCE_TITLES.fetch(reason.to_sym)
      anchor = date.in_time_zone.end_of_day
      ical   = IceCube::Schedule.new(anchor) { |s| s.add_recurrence_rule(IceCube::Rule.daily.count(1)) }.to_ical

      schedule = provider.schedules.where(title: title).where(starts_at: date.all_day).first ||
        provider.schedules.build
      schedule.assign_attributes(title: title, rrule: ical, status: :active)
      schedule.save!
      schedule
    end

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
