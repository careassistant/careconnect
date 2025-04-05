# frozen_string_literal: true

module Webhooks
  module Messenger
    class MessagingJob < ApplicationJob
      include Redis::Objects

      queue_as :default

      sorted_set :messages, expiration: 2.weeks.to_i, global: true

      def perform
        return false unless messages.any?

        count = messages.count
        key   = messages.key

        messages_with_scores = messages.redis.zpopmin(key, count)
        messages_with_scores = [messages_with_scores] if count == 1
        binding.pry

        messages_with_scores.each do |json, _score|
          reply_to JSON.parse(json)
        end
      end

      def reply_to(message)
      end

      class << self
        def page_inbox(message_hash)
          return unless message_hash["object"] == "page"

          tap do
            message_hash["entry"].each do |entry|
              next unless entry["id"] == ENV.fetch("MESSENGER_ASSISTANT_PAGE_ID")

              messages[entry.to_json] = Time.now.utc.to_f
            end
          end
        end
      end
    end
  end
end
