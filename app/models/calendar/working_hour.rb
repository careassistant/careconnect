# frozen_string_literal: true

module Calendar
  class WorkingHour < ApplicationRecord
    belongs_to :owner, polymorphic: true

    WDAY = {
      :sun => 0,
      :mon => 1,
      :tue => 2,
      :wed => 3,
      :thu => 4,
      :fri => 5,
      :sat => 6,
    }

    def wday_sym
      WDAY.key(wday)
    end

    def shift_hours
      { opening.hour.strftime => closing.hour.strftime }
    end

    class << self
      def set_default_for(owner)
        WorkingHours::Config.working_hours.each do |wday, hours|
          hours.each do |range|
            create(
              owner: owner,
              wday: WDAY[wday],
              opening: Chronic.parse(range.first).hour,
              closing: Chronic.parse(range.last).hour,
              timezone: owner.timezone
            )
          end
        end
      end
    end
  end
end
