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
        new_conversation = build(
          owner: messenger.owner || messenger,
          channel: messenger,
          recipient: recipient,
          status: "active"
        )

        latest_conversation = recipient ? latest.where(recipient: recipient) : latest

        latest_conversation.status_active.first || new_conversation.tap(&:save!)
      end
    end

    # NOTE: Messenger Sender ID
    def sender_id
      identity
    end

    [:mark_seen, :typing_on, :typing_off].each do |action|
      define_method(action) do |by:|
        sender_action(action, by: by)
      end
    end

    def reply(text, by:)
      return false if text.blank? && !block_given?

      post("/#{by.recipient.page_id}/messages?access_token=#{by.recipient.page_access_token}") do |json|
        json.recipient do
          json.id sender_id
        end

        if text.present?
          json.messaging_type "RESPONSE"
          json.message do
            json.text text
          end
        elsif block_given?
          yield(json)
        end
      end
      typing_off(by: by)

    end

    def sender_action(type, by:)
      post("/#{by.recipient.page_id}/messages?access_token=#{by.recipient.page_access_token}") do |json|
        json.recipient do
          json.id sender_id
        end
        json.sender_action type
      end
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
