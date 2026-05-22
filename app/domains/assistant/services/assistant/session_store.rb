# frozen_string_literal: true

module Assistant
  module SessionStore
    module_function

    PENDING_KEY = "pending_action"

    def pending?(chat)
      chat.ai_session.is_a?(Hash) && chat.ai_session[PENDING_KEY].present?
    end

    def set_pending(chat, summary:, category:)
      payload = {
        "summary" => summary.to_s.truncate(200),
        "category" => category.to_s,
        "set_at" => Time.current.utc.iso8601
      }
      current = chat.ai_session.is_a?(Hash) ? chat.ai_session : {}
      chat.update!(ai_session: current.merge(PENDING_KEY => payload))
    end

    def clear_pending(chat)
      return unless pending?(chat)
      chat.children.status_open.map(&:status_closed!)
      chat.update!(ai_session: chat.ai_session.except(PENDING_KEY))
    end
  end
end
