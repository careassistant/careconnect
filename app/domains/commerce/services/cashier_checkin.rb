# frozen_string_literal: true

module Commerce
  # Opens a cash-register session for an account at the start of the day.
  # Fails (RecordInvalid) when the account already has an open cashier.
  class CashierCheckin < ApplicationBase
    def call(account:, opening_cash_cents:)
      Commerce::Cashier.create!(
        account: account,
        state: :open,
        opened_at: Time.current,
        opening_cash: Money.new(opening_cash_cents.to_i, Organization.current.currency)
      )
    end
  end
end
