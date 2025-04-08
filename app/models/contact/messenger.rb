# frozen_string_literal: true

module Contact
  class Messenger < Record
    self.ignored_columns = %i[address_line_1 address_line_2 state city zipcode country_code]

    include FaradayConnection
    connection_to(GRAPH_FACEBOOK_URL)

    has_many :conversations, class_name: "Conversation::Record", as: :channel, dependent: :destroy do
      def find_or_create_latest(recipient: nil)
        messenger = proxy_association.owner

        # NOTE: conversatoin owner is messenger, it means there is NO account yet
        # WARN: once messenger record is linked to account,
        # conversation in public tenant will be lost
        # TODO: clean up public conversation cron job
        new_conversation    = build(
          owner: messenger.owner || messenger,
          channel: messenger,
          recipient: recipient
        )

        latest_conversation = recipient ? latest.where(recipient: recipient) : latest

        latest_conversation.first || new_conversation.tap(&:save!)
      end
    end

    # NOTE: Messenger Sender ID
    def sender_id
      identity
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
  end
end
