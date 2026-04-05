# frozen_string_literal: true

module Commerce
  module ChatAgent
    module Tools
      extend ActiveSupport::Concern

      included do
        tools do
          [
            Queue.new(chat: chat),
            AddLineItem.new(chat: chat),
            FinalizeCheckout.new(chat: chat)
          ]
        end
      end
    end
  end
end
