# frozen_string_literal: true

module Contact
  class Messenger < Record
    self.ignored_columns = %i[address_line_1 address_line_2 state city zipcode country_code]

    include FaradayConnection
    connection_to(GRAPH_FACEBOOK_URL)

    events(Publisher.new)

    has_many :conversations,
      class_name: "Conversation::Record",
      as: :channel,
      inverse_of: :channel,
      dependent: :destroy do
      def find_or_create_latest(recipient: nil)
        messenger = proxy_association.owner

        # NOTE: conversation owner is messenger, it means there is NO account yet
        # WARN: once messenger record is linked to account,
        # conversation in public tenant will be lost
        # TODO: clean up public conversation cron job
        latest_conversation = (recipient ? latest.where(recipient: recipient) : latest)
          .where(owner: messenger.owner || messenger)
          .status_active

        latest_conversation.first || latest_conversation.create(last_message_at: Time.zone.now)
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

      # INFO: by not having prefix `/` this will concat
      # to the url GRAPH_FACEBOOK_URL
      post("#{by.recipient.page_id}/messages?access_token=#{by.recipient.page_access_token}") do |json|
        json.recipient do
          json.id sender_id
        end

        if text.present?
          json.messaging_type "RESPONSE"
          json.message do
            # WARN: important that the block does not return any value
            # so call publish event here first
            events.publish("messenger.reply.compose_message", json: json, text: text)
            json.text text
          end
        elsif block_given?
          yield(json)
        end
      end
      typing_off(by: by)
    end

    def sender_action(type, by:)
      post("#{by.recipient.page_id}/messages?access_token=#{by.recipient.page_access_token}") do |json|
        json.recipient do
          json.id sender_id
        end
        json.sender_action type
      end
    end

    def set_persistent_menu(by:)
      post("me/custom_user_settings?access_token=#{by.recipient.page_access_token}") do |json|
        json.psid sender_id
        json.persistent_menu ["default"] do |locale|
          json.locale locale
          json.composer_input_disabled false
          json.call_to_actions [:business_operation, :professional_management] do |type|
            json.type "postback"
            json.title t(:"persistent_menu.#{type}")
            json.payload type
          end
        end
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
