# frozen_string_literal: true

module Webhooks
  module Messenger
    class RouteMessaging < ApplicationBase
      option :messenger_contact
      option :recipient, default: -> {}

      def call(messaging)
        case messaging.with_indifferent_access
        in { message: { text: text } } if text.strip.present?
          conversation.chat(text)
          conversation.update_last_message_at

        in { postback: { title: title, payload: payload, mid: _mid } } if get_started?(title)
          create_demo_account # TODO: remove this once the app bot by fb is approved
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
      end

      def create_demo_account
        email   = ["messenger-", messenger_contact.sender_id, "@example.com"].join
        account = Account.find_or_create_by!(email: email)

        messenger_contact.reply(
          "Your demo account confirmation token *#{account.confirmation_token}*",
          by: conversation
        )
      end

      def done
        # NOTE: individual failure happens per conversation
        Conversation::ChatResponseJob.perform_later(conversation.id) if conversation.queued_messages.any?
      end
    end
  end
end
