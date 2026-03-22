# frozen_string_literal: true

module Assistant
  class ChatAskJob < ApplicationJob
    queue_as :assistant
    retry_on RubyLLM::BadRequestError, wait: :polynomially_longer, attempts: 3

    attr_reader :reply, :account

    def perform(account_id, data)
      @account = Account.find(account_id)
      open_new_chatai if chatai.idle_chat?(since: 1.hour.ago)
      ask(data["message"])
    rescue RubyLLM::BadRequestError => e
      @chatai&.status_error!
      raise e
    end

    def ask(message)
      @reply = chatai.ask(message)
    end

    def chatai
      @chatai ||= Assistant::ChatAI.find_or_create_by!(account: account)
    end

    def open_new_chatai
      chatai.status_closed!
      @chatai = nil
      chatai
    end

    def last_message
      chatai.assistant_messages.assistant_user_conversations.last
    end
  end
end
