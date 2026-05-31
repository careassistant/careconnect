# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::CashierCheckin do
  let(:account) { create(:account) }

  describe ".call" do
    it "opens a cashier with the opening float in the org currency" do
      cashier = described_class.call(account: account, opening_cash_cents: 200_000)

      expect(cashier).to be_persisted
      expect(cashier).to be_open
      expect(cashier.account).to eq(account)
      expect(cashier.opening_cash).to eq(Money.new(200_000, Organization.current.currency))
      expect(cashier.opened_at).to be_present
    end

    it "raises when the account already has an open cashier" do
      create(:commerce_cashier, account: account)

      expect {
        described_class.call(account: account, opening_cash_cents: 100)
      }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end
end
