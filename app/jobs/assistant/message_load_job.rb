# frozen_string_literal: true

# TODO: remove
module Assistant
  class MessageLoadJob < ApplicationJob
    queue_as :assistant
    attr_reader :account

    def perform(account_id, data)
      @account = Account.find(account_id)
      broadcast_messages(
        query_previous_messages(data)
          .map { |message| message.message_record['reply'] }
      )
    end

    def query_previous_messages(data)
      account.messages.last(10)
    end

    def broadcast_messages(load_messages)
      binding.pry if $pry=1
      ChatChannel.broadcast_to(account, { load_messages: })
    end
  end
end
