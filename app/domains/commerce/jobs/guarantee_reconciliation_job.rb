# frozen_string_literal: true

module Commerce
  # Runs the daily guarantee reconciliation for the current tenant.
  # Enqueued from DailyGuaranteeSweepJob (hourly, timezone-gated) and from
  # Cashier close (tenant context restored automatically by Apartment::ActiveJob).
  class GuaranteeReconciliationJob < ApplicationJob
    def perform(date: Time.zone.today)
      ApplicationRecord.transaction do
        Commerce::GuaranteeReconciliation.call(date: date)
        Organization
          .find_by!(tenant_name: Apartment::Tenant.current)
          .update_columns(last_reconciled_on: date)
      end
    rescue => e
      tenant = Apartment::Tenant.current
      Rails.logger.error("[GuaranteeReconciliation] tenant=#{tenant} date=#{date} #{e.class}: #{e.message}")
      Rails.error.report(e)
    end
  end
end
