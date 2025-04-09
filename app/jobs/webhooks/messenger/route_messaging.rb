# frozen_string_literal: true

module Webhooks
  module Messenger
    class RouteMessaging < ApplicationBase
      option :conversation
      option :messenger_contact
      option :recipient, default: -> { conversation.recipient }

      def call(messaging)
        case messaging.with_indifferent_access
        in { message: { text: text } } if text.strip.present?
          conversation.chat(text)

        in { postback: { title: title, payload: payload, mid: _mid } }
          postback(title, payload)

        else
          logger.tagged(job: self.class.name) do
            logger.debug(messaging)
          end
        end
      end

      def postback(_title, payload)
        logger.tagged(job: self.class.name) do
          logger.debug(title: payload)
        end
        conversation.chat(payload)
      end

      def done
        # NOTE: individual failure happens per conversation
        Conversation::ChatResponseJob.perform_later(conversation.id) if conversation.queued_messages.any?
      end
    end
  end
end
