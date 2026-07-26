# frozen_string_literal: true

module Commerce
  # Closes a cash-register session. The human check-out path records the counted
  # closing cash and snapshots the live order/invoice totals. The auto path
  # (used by the daily CashierAutoCloseJob) closes without a counted cash: it
  # leaves closing_cash nil and flags the session as auto_closed. On the human
  # path, closing the last open cashier triggers GuaranteeReconciliationJob via
  # the Cashier#after_update callback; the auto path skips that callback (see
  # Cashier#reconcile_daily_guarantees) since DailyGuaranteeSweepJob already
  # covers the closed day.
  class CashierCheckout < ApplicationBase
    def call(cashier:, closing_cash_cents: nil, auto: false)
      attributes = {
        state: :closed,
        closed_at: Time.current,
        orders_total_cents: cashier.orders_total.cents,
        invoices_total_cents: cashier.invoices_total.cents
      }

      if auto
        attributes[:auto_closed]        = true
        attributes[:closing_cash_cents] = nil
      else
        currency                  = Organization.current.currency
        attributes[:closing_cash] = Money.new(closing_cash_cents.to_i, currency)
      end

      cashier.update!(**attributes)
      cashier
    end
  end
end
