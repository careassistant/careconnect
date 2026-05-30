# frozen_string_literal: true

module Commerce
  # Runs the daily guarantee reconciliation. Enqueued from Cashier close (in the
  # tenant context, restored automatically by Apartment::ActiveJob).
  class GuaranteeReconciliationJob < ApplicationJob
    def perform(date: Time.zone.today)
      Commerce::GuaranteeReconciliation.call(date: date)
    end
  end
end
