# frozen_string_literal: true

module Conversation
  class ChatResponseJob < ApplicationJob
    queue_as :conversation

    attr_reader :conversation

    # WARN: executes on public tenant
    def perform(conversation_id)
      @conversation = Record.find conversation_id

      enqueue_messages.or(retry_last_user_message)
    rescue => e
      # TODO: fix enqueued_messages here
      # enqueued_messages.each do |json, _score|
      #   conversation.failed_messages[json] = Time.now.utc.to_f
      # end

      logger.tagged(job: self.class.name) do
        logger.error(e.to_s)
      end
      raise e
    ensure
      send_failure_reply(conversation) if conversation.status_failure?
    end

    def send_failure_reply(conversation)
    end

    def retry_last_user_message
      return Failure(:last_message_is_not_user) if conversation.assistant.messages.last.role == "user"

      conversation.assistant.run!
      Success(:assistant_run)
    end

    def enqueue_messages
      return Failure(:no_enqueued_messages) unless conversation.queued_messages.any?

      conversation.read_enqueued_messages
      conversation.send_reply_to_channel
      Success(:replied_to_enqueued_message)
    end
  end
end
