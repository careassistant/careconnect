# frozen_string_literal: true

module Calendar
  # Nightly: terminating (once) schedules whose occurrence has passed are no
  # longer blocking — flip upcoming/active → occured so they stop excluding the
  # owner from availability. Recurring schedules have ends_at = nil and are
  # skipped. Runs per tenant. Replaces the schedule.rb status-cron TODO.
  class ExpireSchedulesJob < ApplicationJob
    def perform
      Organization.find_each do |organization|
        organization.switch do
          Calendar::Schedule
            .where(status: %i[upcoming active])
            .where.not(ends_at: nil)
            .where(ends_at: ...Time.current)
            .update_all(status: Calendar::Schedule.statuses[:occured], updated_at: Time.current)
        rescue => e
          Rails.logger.error("[ExpireSchedules] org=#{organization.id} #{e.class}: #{e.message}")
        end
      end
    end
  end
end
