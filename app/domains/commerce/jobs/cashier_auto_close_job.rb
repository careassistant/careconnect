# frozen_string_literal: true

module Commerce
  # Hourly dispatcher: for each organization, when it is midnight in the org's
  # local timezone, force-closes every open cashier via CashierCheckout's auto
  # path (no counted cash; flagged auto_closed). This prevents cashiers from
  # being left open across days and lets end-of-day guarantee reconciliation run.
  class CashierAutoCloseJob < ApplicationJob
    def perform
      Organization.find_each do |organization|
        organization.switch do
          Time.use_zone(organization.timezone) do
            next unless Time.current.hour == 0

            Commerce::Cashier.open.find_each do |cashier|
              Commerce::CashierCheckout.call(cashier:, auto: true)
            rescue => e
              Rails.logger.error(
                "[CashierAutoClose] org=#{organization.id} cashier=#{cashier.id} #{e.class}: #{e.message}"
              )
            end
          end
        end
      rescue => e
        Rails.logger.error("[CashierAutoClose] org=#{organization.id} #{e.class}: #{e.message}")
      end
    end
  end
end
