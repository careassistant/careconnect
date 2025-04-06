# frozen_string_literal: true

module Webhooks
  module Messenger
    class MessagingJob < ApplicationJob
      include Redis::Objects

      queue_as :default

      sorted_set :queued_messages, expiration: 2.weeks.to_i, global: true
      sorted_set :failed_messages, expiration: 3.days.to_i, global: true

      # WARN: executes on public tenant
      def perform
        return false unless self.class.queued_messages.any?

        chat_messages_with_scores = from(:queued_messages)
        respond_to(chat_messages_with_scores)
      rescue => e
        chat_messages_with_scores.each do |json, _score|
          self.class.failed_messages[json] = Time.now.utc.to_f
        end

        logger.tagged(job: self.class.name) do
          logger.error(e.to_s)
        end
      end

      def from(source_messages)
        count = self.class.send(source_messages).count
        key   = self.class.send(source_messages).key

        messages_with_scores = self.class.send(source_messages).redis.zpopmin(key, count)
        count == 1 ? [messages_with_scores] : messages_with_scores
      end

      def respond_to(messages_with_scores)
        messaging_entries = []
        messages_with_scores.each do |json, _score|
          messaging_entries << JSON.parse(json).fetch("messaging")
        end

        for_each_messenger_messages(messaging_entries) do |messenger_contact, messages|
          Organization.switch(messenger_contact.tenant_name) do
            conversation = messenger_contact.conversations.find_or_create_latest
            messages.each do |text|
              conversation.chat(text)
            end
            # NOTE: individual failure happens per conversation
            Conversation::ChatResponseJob.perform_later(conversation.id)
          end
        end
      end

      def for_each_messenger_messages(entries, &)
        entries.flatten.group_by do |messaging|
          messenger_contact(messaging.dig("sender", "id"))
        end.transform_values do |value|
          value
            .sort_by { |messaging| messaging.dig("timestamp") }
            .map { |messaging| messaging.dig("message", "text") }
        end.each(&)
      end

      def reply_to(entry)
        entry["messaging"].each do |message|
          sender_id = message.dig("sender", "id")
          conversation(sender_id).reply(message.dig("message", "text"))
        end
      end

      def messenger_contact(identifier)
        Contact::Messenger.find_or_create_by(identity: identifier)
      end

      class << self
        def page_inbox(message_hash)
          return unless message_hash["object"] == "page"

          tap do
            message_hash["entry"].each do |entry|
              next unless entry["id"] == ENV.fetch("MESSENGER_ASSISTANT_PAGE_ID")

              queued_messages[entry.to_json] = Time.now.utc.to_f
            end
          end
        end
      end
    end
  end
end
