# frozen_string_literal: true

module Calendar
  class WorkingHour < ApplicationRecord
    include ToStringAttributes

    belongs_to :owner, polymorphic: true

    def wday_sym
      WDAY.key(wday)
    end

    def wday_name
      Chronic.parse(wday_sym.to_s).strftime("%A")
    end

    def hours(format: "%H:%M")
      # format: %-l%P => 9am
      {opening.hour.strftime(format: format) => closing.hour.strftime(format: format)}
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
