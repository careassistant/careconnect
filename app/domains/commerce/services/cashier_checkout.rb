# frozen_string_literal: true

module Commerce
  # Closes a cash-register session at the end of the day: records the counted
  # closing cash and snapshots the live order/invoice totals into their columns.
  # Closing the last open cashier triggers GuaranteeReconciliationJob via the
  # Cashier#after_update callback.
  class CashierCheckout < ApplicationBase
    def call(cashier:, closing_cash_cents:)
      currency = Organization.current.currency

      cashier.update!(
        state: :closed,
        closed_at: Time.current,
        closing_cash: Money.new(closing_cash_cents.to_i, currency),
        orders_total_cents: cashier.orders_total.cents,
        invoices_total_cents: cashier.invoices_total.cents
      )
      cashier
    end
  end
end
