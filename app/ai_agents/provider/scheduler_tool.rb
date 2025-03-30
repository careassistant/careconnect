# frozen_string_literal: true

module Provider
  class SchedulerTool < ApplicationTool
    def list_available
      Record.available_on(datetime: Time.zone.now.beginning_of_day)
    end

    def register_absence(provider_code:)
    end
  end
end
