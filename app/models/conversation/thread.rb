# frozen_string_literal: true

module Conversation
  class Thread < ApplicationRecord
    include Hashid::Rails

    CODE_CHARSET = "abcdefghijklmnopqrstuvwxyz" +
                   "ABDEFGHIJKLMNOPQRSUVWXYZ" +
                   "1234567890"

    enum :status, {draft: 0, sent: 1, received: 2, read: 3, unread: 4, unsent: 5, removed: 6}, prefix: true
    enum :role, {system: 0, user: 1, assistant: 2, tool: 3, tool_call: 4}

    belongs_to :record
    belongs_to :author, optional: true # Contact::Messenger
    belongs_to :recipient, optional: true # Contact::FacebookPage

    class << self

      def commit_llm_messages(conversation)
        conversation.llm_messages.each_slice(50) do |messages|
          transaction do
            messages.each do |json|
              hash = JSON.parse(json)
              received_at = Time.zone.parse(hash.fetch('at'))
              create(
                record: conversation,
                received_at: received_at,
                llm_message: hash.fetch("yaml")
              )
            end
          end
        end
      end
    end

    def llm_message=(yaml_dump)
      message_class = record.assistant.messages.first.class
      message = YAML.load(yaml_dump, permitted_classes: [message_class])

      self.message_identifier = 'CT-' + Hashids.new(
        [
          record.hashid,
          yaml_dump
        ].join(':'),
        32,
        CODE_CHARSET
      ).encode(received_at.to_f)

      if message.tool_calls.any?
        self.role = 'tool_call'
        self.body = message.tool_calls.map {|t| t.dig('function').to_json }.join("\n")
      else
        self.role = message.role
        self.body = message.content.presence
      end
    end
  end
end
