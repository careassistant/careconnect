# frozen_string_literal: true

module Conversation
  class RecordArchiveJob < ApplicationJob
    queue_as :default

    good_job_control_concurrency_with(
      key: lambda {
        self.class.concurrency_key(*arguments)
      }
    )

    def perform(conversation_id)
      Record.find(conversation_id).status_archived!
    end
  end
end
