# frozen_string_literal: true

module Assistant
  # Entry point for user chat turns.
  #
  # Called from Assistant::ChatChannel#ask with the account id and a payload
  # hash like {"message" => "..."} from the frontend. Locates the account's
  # chat, switches into the account's organization tenant, then delegates the
  # turn to Assistant::ReactAgent.
  class ReactChatJob < BaseJob
    def perform(account_id, data)
      account              = Account.find(account_id)
      organization         = account.current_tenant
      Current.account      = account
      Current.organization = organization

      organization.switch do
        chat    = resolve_chat(account: account)
        message = extract_message(data)

        set_sentry_context(chat, message)
        Assistant::ReactAgent.new(chat: chat).call(message: message)
      end
    end

    private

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

    def resolve_chat(account:)
      record = Chat.status_open.find_or_create_by!(account: account)
      if record.idle_chat?(since: 12.hours.ago)
        record.status_closed!
        record = Chat.create!(account: account)
      end
      record
    end
  end
end
