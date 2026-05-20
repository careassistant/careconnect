# frozen_string_literal: true

module Assistant
  module ConfirmGate
    module_function

    AFFIRMATIVE     = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i
    NEGATIVE        = /\A\s*(no|n|cancel|stop|wait|don't|huwag|hindi)\s*[.!]?\s*\z/i
    CONFIRM_REQUEST = %r{\b(confirm\??|yes/no|y/n|proceed\??|shall i|should i)\b}i

    def affirmative?(message)
      message.to_s.match?(AFFIRMATIVE)
    end

    def negative?(message)
      message.to_s.match?(NEGATIVE)
    end

    def confirmation_request?(text)
      text.to_s.match?(CONFIRM_REQUEST)
    end

    def evaluate(chat, user_message)
      return :closed unless chat.ai_session.is_a?(Hash) && chat.ai_session["pending_action"].present?
      return :closed unless affirmative?(user_message)

      :open
    end
  end
end
