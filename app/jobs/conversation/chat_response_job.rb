# frozen_string_literal: true

module Conversation
  class ChatResponseJob < ApplicationJob
    queue_as :conversation

    def perform(*args)
      # Do something later
    end
  end
end
