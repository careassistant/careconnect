# frozen_string_literal: true

module Provider
  module ChatAgent::Tools
    extend ActiveSupport::Concern

    included do
      tools do
        [
          Find.new(chat: chat)
          # Create.new(chat: chat),
          # Update.new(chat: chat)
        ]
      end
    end
  end
end
