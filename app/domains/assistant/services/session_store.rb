# frozen_string_literal: true

module Assistant
  # Single source of truth for "is there a pending action awaiting the user".
  # Pending state lives on the PARENT chat's ai_session (key "awaiting"), not on
  # child dispatch/desk chats.
  module SessionStore
    module_function

    def pending?(chat)
      chat.ai_session.is_a?(Hash) && chat.ai_session["awaiting"].present?
    end

    def clear(chat)
      chat.update!(ai_session: {})
    end
  end
end
