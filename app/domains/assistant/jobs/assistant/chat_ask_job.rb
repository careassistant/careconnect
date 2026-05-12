# frozen_string_literal: true

module Assistant
  class ChatAskJob < BaseJob
    def perform(account_id, data)
      @account             = Account.find(account_id)
      Current.account      = @account
      Current.organization = Organization.current
      audited_current_account do
        open_new_chatai if chatai.idle_chat?(since: 1.hour.ago)
        ask(data["message"])
      end
    rescue RubyLLM::BadRequestError => e
      @chatai&.status_error!
      raise e
    end

    def ask(message)
      if Current.organization&.care_connect_v2?
        Assistant::AI::Router.new(chatai).route(message)
        return
      end

      router = Assistant::IntentRouter.new(chatai, message)
      if router.routed?
        router.execute
      else
        @reply = chatai.ask(message)
      end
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
