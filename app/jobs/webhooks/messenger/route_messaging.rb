# frozen_string_literal: true

module Webhooks
  module Messenger
    class RouteMessaging < ApplicationBase
      option :messenger_contact
      option :recipient, default: -> {}

      def call(messaging)
        case messaging.with_indifferent_access
        in { message: { text: text } } if text.strip.present? && Organization.public? && demo_account?(text)
          # TODO: remove this once the app bot by fb is approved
          create_and_confirm_demo_account
          conversation.chat("demo account confirmed, congratulate the user")
          conversation.chat("introduce yourself")

        in { message: { text: text } } if text.strip.present?
          conversation.chat(text)
          conversation.update_last_message_at

        in { postback: { title: title, payload: payload, mid: _mid } } if get_started?(title)
          get_started(payload)

        in { postback: { title: _title, payload: assistant, mid: _mid } } if available_assistant?(assistant)
          switch_assistant(assistant)

        else
          logger.tagged(job: self.class.name) do
            logger.debug(messaging)
          end
        end
      end

      def available_assistant?(assistant)
        Organization.current.available_assistants.include?(assistant)
      end

      def conversation
        @conversation ||= messenger_contact.conversations.find_or_create_latest(recipient: recipient)
      end

      def get_started?(value)
        value == "Get Started"
      end

      def get_started(payload)
        conversation.chat(payload)
        conversation.update_last_message_at
      end

      def switch_assistant(assistant)
        conversation.update(state: assistant)
        conversation.chat("introduce yourself")
        conversation.channel.events.subscribe("messenger.reply.compose_message") do |event|
          json = event[:json]
          json.quick_replies quick_replies_for(conversation) do |quick_reply|
            json.content_type "text"
            json.title conversation.channel.t(:"quick_replies.#{quick_reply}")
            json.payload quick_reply
          end
        end
      end

      def quick_replies_for(conversation)
        if conversation.state == "professional_management"
          [:show_pros, :add_pro]
        else
          [:show_available_pros, :queue_customer]
        end
      end

      def create_and_confirm_demo_account
        email   = ["messenger-", messenger_contact.sender_id, "@example.com"].join
        account = Account.find_or_create_by!(email: email)

        Organization.current.affiliations.create!(account: account, roles:[:owner])

        signup_tool = Account::SignUpTool.new(conversation: conversation)
        signup_tool.confirm_account(
          account_code: account.id,
          account_name: ["demo user", messenger_contact.sender_id].join(' '),
          organization_name: '_',
          organization_address: '_',
          profile_name: '_'
        )
        @conversation = nil
        signup_tool.associate_channel_to(account)
      end

      def demo_account?(gid)
        # NOTE: to tag org as demo account
        # Organization.current.to_signed_global_id(for: 'messenger_demo').to_s
        org = GlobalID::Locator.locate_signed(gid, for: 'messenger_demo')
        return false if org.blank?

        org.switch! && true
      rescue
        false
      end

      def done
        # NOTE: individual failure happens per conversation
        Conversation::ChatResponseJob.perform_later(conversation.id) if conversation.queued_messages.any?
      end
    end
  end
end
