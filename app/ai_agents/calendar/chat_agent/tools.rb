# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    extend ActiveSupport::Concern

    included do
      tools do
        [
          Queue.new(chat: chat),
          WaitingList.new(chat: chat),
        ]
      end
    end
  end
end
