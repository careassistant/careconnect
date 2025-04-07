# frozen_string_literal: true

module Webhooks
  module Meta
    class MessageDeliveriesJob < ApplicationJob
      queue_as :default

      def perform(*args)
        # Do something later
      end

      class << self
        def receive(messages)

        end
      end
    end
  end
end
