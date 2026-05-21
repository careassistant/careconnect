# frozen_string_literal: true

module Assistant
  module ConfirmGate
    module_function

    AFFIRMATIVE     = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i
    NEGATIVE        = /\A\s*(no|n|cancel|stop|wait|don't|huwag|hindi)\s*[.!]?\s*\z/i
    CONFIRM_REQUEST = %r{\b(confirm\??|yes/no|y/n|proceed\??|shall i|should i)\b}i
    OPTION_PICK     = /\A\s*\(?([1-9])\)?\s*[.!]?\s*\z/
    OPTION_REQUEST  = /^\s*\(\d+\)\s+\S/

    def affirmative?(message)
      message.to_s.match?(AFFIRMATIVE)
    end

    def negative?(message)
      message.to_s.match?(NEGATIVE)
    end

    def confirmation_request?(text)
      CONFIRM_REQUEST.match?(text.to_s) || OPTION_REQUEST.match?(text.to_s)
    end

    def option_pick?(message)
      OPTION_PICK.match?(message.to_s)
    end

    def option_pick(message)
      m = OPTION_PICK.match(message.to_s)
      m && m[1].to_i
    end

    def evaluate(chat, user_message)
      return :closed unless chat.ai_session.is_a?(Hash) && chat.ai_session["pending_action"].present?
      return :open if affirmative?(user_message) || option_pick?(user_message)

      :closed
    end
  end
end
