# frozen_string_literal: true

module Conversation
  class ChatResponseJob < ApplicationJob
    queue_as :conversation

    def perform(conversation_id)
      # Do something later
    end
  end
end
