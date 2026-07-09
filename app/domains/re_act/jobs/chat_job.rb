# frozen_string_literal: true

module ReAct
  class ChatJob < ApplicationJob
    queue_as :re_act
    retry_on RubyLLM::BadRequestError, wait: :polynomially_longer, attempts: 3

    # Host policy, not ReAct's: how long a conversation stays resumable
    # before a new message starts a fresh chat instead.
    IDLE_AFTER = 6.hours

    # A static descriptor, not per-turn intent: the root assistant chat is an
    # open-ended conversation, so its goal column can't hold "what the staff
    # wants" without going stale. Each turn — including the first — travels
    # as a user message instead (ReAct.run's persist_plain_message), so this
    # text never reaches the model (ActsAsChatSession only asks the goal on
    # a chat with zero user messages).
    ASSISTANT_GOAL = "Open-ended staff assistant conversation"

    def perform(account_id, data)
      account              = Account.find(account_id)
      organization         = account.current_tenant
      Current.account      = account
      Current.organization = organization

      organization.switch do
        message = extract_message(data)
        chat    = resume_or_spawn(account:)

        set_sentry_context(chat, message)
        # Flush the turn's records to the live UI as each turn completes,
        # instead of one batch at the end — see ReAct::Broadcaster#push.
        envelope = ReAct.run(chat:, run_at: Time.zone.now, message:) { Broadcaster.push }
        clear_fence(chat, envelope)
      end
    end

    private

    # The superseded loser writes nothing it no longer owns — including the
    # fence key the successor is running under (spec §8.2 rule 3).
    def clear_fence(chat, envelope)
      return unless ReAct::AgentRunJob::TERMINAL_STATUSES.include?(envelope[:status])
      return if envelope[:reason] == :superseded

      ReAct::Infrastructure::Signals::RedisFenceSignal.clear!(chat.root.id)
    end

    # → the chat to run. The message always rides as the turn (ReAct.run
    # persists it): the first user turn on a fresh spawn, the next turn /
    # pending decision on a resumed chat.
    def resume_or_spawn(account:)
      resolve_chat(account:) || ReAct.spawn(ReAct::AssistantAgent, goal: ASSISTANT_GOAL, account:)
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
