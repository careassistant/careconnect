# frozen_string_literal: true

module Conversation
  class RecordArchiveJob < ApplicationJob
    queue_as :default

    good_job_control_concurrency_with(
      key: lambda {
        "#{Apartment::Tenant.current}-#{self.class.name}-#{arguments.join(".")}"
      }
    )

    def perform(conversation_id)
      Record.find(conversation_id).status_archived!
    end

    class << self
      def reschedule_or_perform_tomorrow(*args)
        scheduled_job = GoodJob::Job.where(finished_at: nil)
          .find_by!(concurrency_key: "#{Apartment::Tenant.current}-#{name}-#{args.join(".")}")
        scheduled_job.update(scheduled_at: 1.day.from_now)
      rescue ActiveRecord::RecordNotFound
        set(wait_until: 1.day.from_now).perform_later(*args)
      end
    end
  end
end
