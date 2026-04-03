# frozen_string_literal: true

module Commerce
  module ChatAgent::Tools
    extend ActiveSupport::Concern

    included do
      tools do
        [
          Queue.new(chat: chat),
        ]
      end
    end
  end
end
