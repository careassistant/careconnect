# frozen_string_literal: true

module Provider
  module_function

  include Translation

  def table_name_prefix
    "provider_"
  end

  def available_today
    Profile.all
  end
end
