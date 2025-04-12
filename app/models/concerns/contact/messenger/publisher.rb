# frozen_string_literal: true

module Contact
  class Messenger::Publisher < ApplicationBase
    include Dry::Events::Publisher[:messenger_publisher]

    register_event("messenger.reply.compose_message")
  end
end
