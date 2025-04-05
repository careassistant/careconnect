# frozen_string_literal: true

module Contact
  class Messenger < Record
    MESSENGER_GRAPH_URL = "https://graph.facebook.com/v22.0"

    has_many :conversations, class_name: "Conversation::Record", as: :channel, dependent: :destroy do
      def find_or_create_latest
        messenger = proxy_association.owner

        # NOTE: messenger.owner means there is not account yet
        # TODO: once messenger record is linked to account, we need to update
        # all conversations owner to the account

        new_conversation = build(
          owner: messenger.owner || messenger,
          channel: messenger
        )

        latest.first || new_conversation.tap(&:save!)
      end
    end

    def read
    end

    def composing_reply
    end

    def reply(message)
    end

    class << self
      def get_profile(_sender_id)
        # Faraday.get(
        #   "#{MESSENGER_GRAPH_URL}/#{sender_id}",
        #   params: {
        #     access_token: ENV.fetch('MESSENGER_ASSISTANT_TOKEN'),
        #     fields: "first_name,last_name"
        #   }
        # )
        {
          first_name: "Peter",
          last_name: "Chang"
        }
      end
    end
  end
end
