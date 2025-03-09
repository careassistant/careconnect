# frozen_string_literal: true

module Calendar
  class Schedule < ApplicationRecord
    belongs_to :owner, polymorphic: true

    enum :status, [
      :open,
      :holiday,
      :out_of_office,
      :sick,
      :closed
    ]

    def to_s
      schedule.to_s
    end

    def schedule
      @schedule ||= IceCube::Schedule.new do |s|
        s.add_recurrence_rule(
          IceCube::Rule.from_ical(rrule)
        )
      end.to_s
    end
  end
end
