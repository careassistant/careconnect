# frozen_string_literal: true

module Conversation
  class Record < ApplicationRecord
    include Hashid::Rails

    enum :status, {active: 0, archived: 1}, prefix: true

    serialize :messages, coder: YAML

    belongs_to :owner

    belongs_to :author # Contact::Messenger
    belongs_to :recipient # Contact::FacebookPage

    has_many :threads, dependent: :destroy

    scope :latest, -> { active.where(last_message_at: 1.day.ago..) }

    def last_message_content_by(role: "user")
      index = assistant.messages.rindex { |m| m.role == role }
      assistant.messages[index].content
    end

    def assistant
      @assistant ||= agent.assistant
    end

    def agent
      @agent ||= Practitioner::AdministratorAgent.new(practitioner: author)
    end
  end
end
