# frozen_string_literal: true

module Assistant
  # Entry point for user chat turns.
  #
  # Called from Assistant::ChatChannel#ask with the account id and a payload
  # hash like {"message" => "..."} from the frontend. Locates the account's
  # chat, switches into the account's organization tenant, then delegates the
  # turn to Assistant::Orchestrator.
  class ChatAskJob < BaseJob
    queue_as :assistant

    def perform(account_id, data)
      account              = Account.find(account_id)
      organization         = account.current_tenant
      Current.account      = account
      Current.organization = organization

      organization.switch do
        chat    = Chat.status_open.find_or_create_by!(account: account)
        message = extract_message(data)

        Orchestrator.new(chat: chat).call(message: message)
      end
    end

    private

    def extract_message(data)
      return data if data.is_a?(String)
      return data[:message] || data["message"] if data.is_a?(Hash)

      data.to_s
    end
  end
end
