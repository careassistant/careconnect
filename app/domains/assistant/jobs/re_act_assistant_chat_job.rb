# frozen_string_literal: true

module Assistant
  class ReActAssistantChatJob < BaseJob
    # Host policy, not ReAct's: how long a conversation stays resumable
    # before a new message starts a fresh chat instead.
    IDLE_AFTER = 6.hours

    def perform(account_id, data)
      account              = Account.find(account_id)
      organization         = account.current_tenant
      Current.account      = account
      Current.organization = organization

      organization.switch do
        message    = extract_message(data)
        chat, turn = resume_or_spawn(account:, message:)

        set_sentry_context(chat, message)
        ReAct.run(chat:, run_at: Time.zone.now, message: turn)
      end
    end

    private

    # → [chat, message-for-run]. A fresh spawn carries the message as its
    # goal (the first turn), so nothing is left to pass to ReAct.run; a
    # resumed chat gets it as the next turn / pending decision.
    def resume_or_spawn(account:, message:)
      chat = resolve_chat(account:)
      return [chat, message] if chat

      [ReAct.spawn(ReAct::AssistantAgent, goal: message, account:), nil]
    end

    def resolve_chat(account:)
      chat = ReAct::AssistantAgent.find_chat(account:)
      return chat if chat.nil? || !idle?(chat)

      chat.close!
      nil
    end

    def idle?(chat)
      last_activity_at = chat.messages.maximum(:created_at) || chat.created_at
      last_activity_at < IDLE_AFTER.ago
    end

    def set_sentry_context(chat, message)
      account = chat.account
      Sentry.set_tags(
        chat_id: chat.id,
        account_id: account&.hashid,
        organization: account&.current_tenant&.tenant_name,
        message: message
      )
      Sentry.set_user(id: account.id) if account.present?
    end

    def extract_message(data)
      return data if data.is_a?(String)
      return data[:message] || data["message"] if data.is_a?(Hash)

      data.to_s
    end
  end
end
