# frozen_string_literal: true

module Conversation
  class ChatResponseJob < ApplicationJob
    queue_as :conversation

    # WARN: executes on public tenant
    def perform(conversation_id)
      conversation = Record.find conversation_id

      return false unless conversation.queued_messages.any?

      enqueued_messages = conversation.read_enqueued_messages
      conversation.send_reply_to_channel
      conversation.update(last_message_at: Time.zone.now)
    rescue => e
      enqueued_messages.each do |json, _score|
        conversation.failed_messages[json] = Time.now.utc.to_f
      end

      logger.tagged(job: self.class.name) do
        logger.error(e.to_s)
      end
      raise e
    ensure
      send_failure_reply(conversation) if conversation.status_failure?
    end

    def send_failure_reply(conversation)
    end
  end
end
