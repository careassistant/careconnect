# frozen_string_literal: true

module Webhooks
  module Messenger
    class MessageDeliveriesJob < ApplicationJob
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

      def recipients
      end

      def respond_to(messages_with_scores)
        messaging_entries = []
        sender_ids        = []
        recipient_ids     = []

        messages_with_scores.each do |json, _score|
          entries = JSON.parse(json).fetch("messaging")
          entries.each do |entry|
            sender_ids << entry.dig("sender", "id")
            recipient_ids << entry.dig("recipient", "id")
          end
          messaging_entries << entries
        end
        messaging_entries.flatten!

        # NOTE: query all contact messenger by identifier
        senders = Contact::Messenger.where(identity: sender_ids).index_by(&:identity)

        # NOTE: query all recipients by identifier
        recipients = Contact::FacebookPage.where(identity: recipient_ids).index_by(&:identity)

        # NOTE: nil recipient for MESSENGER_ASSISTANT_PAGE_ID
        recipients[MessengerAssistant::FacebookPage.new.page_id] = nil

        for_each_messenger_messages(messaging_entries) do |key, messages|
          sender_id, recipient_id = key
          # WARN: skip for UNIDENTIFIED recipient_id
          next unless recipients.key?(recipient_id)

          messenger_contact = senders[sender_id] || Contact::Messenger.create(identity: sender_id)
          recipient         = recipients[recipient_id]

          Organization.switch(messenger_contact.tenant_name) do
            # NOTE: recipient_id becomes the topic_identifier
            conversation = messenger_contact.conversations.find_or_create_latest(recipient: recipient)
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
          [
            messaging.dig("sender", "id"),
            messaging.dig("recipient", "id")
          ]
        end.transform_values do |value|
          value
            .sort_by { |messaging| messaging.dig("timestamp") }
            .map { |messaging| messaging.dig("message", "text") }
        end.each(&)
      end

      class << self
        def receive(message_hash)
          return unless message_hash["object"] == "page"

          fb = MessengerAssistant::FacebookPage.new
          tap do
            message_hash["entry"].each do |entry|
              next unless entry["id"] == fb.page_id

              queued_messages[entry.to_json] = Time.now.utc.to_f
            end
          end
        end
      end
    end
  end
end
