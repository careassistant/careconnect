# frozen_string_literal: true

module Commerce
  # Hourly dispatcher: checks each organization's local time and enqueues
  # GuaranteeReconciliationJob when it is 1am. The last_reconciled_on guard
  # on Organization prevents the sweep from re-enqueueing the same day's reconciliation
  # across multiple hourly ticks.
  class DailyGuaranteeSweepJob < ApplicationJob
    def perform
      Organization.find_each do |organization|
        organization.switch do
          Time.use_zone(organization.timezone) do
            next unless Time.current.hour == 1
            next if organization.last_reconciled_on == Date.yesterday

            Commerce::GuaranteeReconciliationJob.perform_later(date: Date.yesterday)
          end
        end
      rescue => e
        Rails.logger.error("[DailyGuaranteeSweep] org=#{organization.id} #{e.class}: #{e.message}")
      end
    end
  end
end
