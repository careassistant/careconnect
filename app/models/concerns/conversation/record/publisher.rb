# frozen_string_literal: true

module Conversation
  class Record::Publisher < ApplicationBase
    include Dry::Events::Publisher.new(:conversation_record_publisher)

    register_event("replied_to_channel")
  end
end
