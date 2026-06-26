# frozen_string_literal: true

module Provider
  module_function

  include Translation

  def table_name_prefix
    "provider_"
  end

  def available_today
    Profile.status_active.available_on(datetime: Time.zone.now.all_day)
  end
end
