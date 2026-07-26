# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::CashierCheckout do
  let(:account) { create(:account) }
  let(:cashier) { create(:commerce_cashier, account: account, opening_cash_cents: 200_000) }

  describe ".call" do
    it "closes the cashier with the counted closing cash" do
      described_class.call(cashier: cashier, closing_cash_cents: 1_165_000)

      expect(cashier.reload).to be_closed
      expect(cashier.closing_cash).to eq(Money.new(1_165_000, Organization.current.currency))
      expect(cashier.closed_at).to be_present
    end

    it "snapshots order and invoice totals into their columns" do
      create(:commerce_invoice, :paid, cashier: cashier, total_cents: 120_000)
      create(:commerce_order, cashier: cashier).update_columns(status: "completed", total_cents: 845_000)

      described_class.call(cashier: cashier, closing_cash_cents: 0)

      expect(cashier.reload.invoices_total_cents).to eq(120_000)
      expect(cashier.reload.orders_total_cents).to eq(845_000)
    end

    context "when auto-closing" do
      it "closes without a counted cash and flags auto_closed" do
        described_class.call(cashier: cashier, auto: true)

        cashier.reload
        expect(cashier).to be_closed
        expect(cashier.auto_closed).to be(true)
        expect(cashier.closing_cash).to be_nil
        expect(cashier.closed_at).to be_present
      end

      it "still snapshots order and invoice totals" do
        create(:commerce_invoice, :paid, cashier: cashier, total_cents: 120_000)
        create(:commerce_order, cashier: cashier).update_columns(status: "completed", total_cents: 845_000)

        described_class.call(cashier: cashier, auto: true)

        cashier.reload
        expect(cashier.invoices_total_cents).to eq(120_000)
        expect(cashier.orders_total_cents).to eq(845_000)
      end
    end
  end
end
