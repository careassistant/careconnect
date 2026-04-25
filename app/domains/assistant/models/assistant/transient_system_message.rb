# frozen_string_literal: true

module Assistant
  class TransientSystemMessage < ActiveSupport::CurrentAttributes
    attribute(
      :available_providers_today,
      :customer_in_session_list,
      :customer_waiting_list
    )
  end
end
