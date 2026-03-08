# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    extend ActiveSupport::Concern

    included do
      tools do
        [
          Queue.new(chat: chat),
          WaitingList.new(chat: chat),
          StartSession.new(chat: chat),
          FinishSession.new(chat: chat),
          InSessionList.new(chat: chat)
        ]
      end
    end
  end
end
