# frozen_string_literal: true

module Commerce
  # Nightly safety net: reconciles the just-ended day for every organization in
  # case no cashier close fired that day. Idempotent with the at-close path
  # (guarantees are keyed off a per-day org-billed source invoice), so overlap is
  # harmless. Runs from the public tenant and switches into each org explicitly.
  class DailyGuaranteeSweepJob < ApplicationJob
    def perform
      Organization.find_each do |organization|
        organization.switch do
          Time.use_zone(organization.timezone) do
            Commerce::GuaranteeReconciliation.call(date: Date.yesterday)
          end
        end
      rescue => e
        Rails.logger.error("[DailyGuaranteeSweep] org=#{organization.id} #{e.class}: #{e.message}")
      end
    end
  end
end
