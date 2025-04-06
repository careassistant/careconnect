# frozen_string_literal: true

module Contact
  class Messenger < Record
    MESSENGER_GRAPH_URL = "https://graph.facebook.com/v22.0"

    has_many :conversations, class_name: "Conversation::Record", as: :channel, dependent: :destroy do
      def find_or_create_latest
        messenger = proxy_association.owner

        # NOTE: conversatoin owner is messenger, it means there is NO account yet
        # WARN: once messenger record is linked to account,
        # conversation in public tenant will be lost
        # TODO: clean up public conversation cron job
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

    def tenant_name
      case owner
      when Account
        owner.current_tenant_name
      else
        "public"
      end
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
