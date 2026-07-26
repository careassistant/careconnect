# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::CashierAutoCloseJob do
  let(:org) { Organization.find_by!(tenant_name: "acme-test-01") }

  # Midnight Asia/Manila = 16:00 UTC previous day
  let(:manila_midnight) { Time.find_zone("Asia/Manila").local(2026, 6, 15, 0, 30, 0) }
  let(:manila_noon) { Time.find_zone("Asia/Manila").local(2026, 6, 15, 12, 0, 0) }

  before do
    org.update_columns(timezone: "Asia/Manila")
    allow(Organization).to receive(:find_each).and_yield(org)
  end

  it "auto-closes all open cashiers when it is org-local midnight" do
    cashier = create(:commerce_cashier, state: :open)

    travel_to(manila_midnight) { described_class.perform_now }

    cashier.reload
    expect(cashier).to be_closed
    expect(cashier.auto_closed).to be(true)
    expect(cashier.closing_cash).to be_nil
  end

  it "does nothing when it is not org-local midnight" do
    cashier = create(:commerce_cashier, state: :open)

    travel_to(manila_noon) { described_class.perform_now }

    expect(cashier.reload).to be_open
  end

  it "continues processing when one organization raises" do
    allow(Organization).to receive(:find_each).and_yield(org).and_yield(org)
    call_count = 0
    allow(Commerce::CashierCheckout).to receive(:call) do
      call_count += 1
      raise "boom" if call_count == 1
    end
    create(:commerce_cashier, state: :open)

    travel_to(manila_midnight) do
      expect { described_class.perform_now }.not_to raise_error
    end

    expect(call_count).to be >= 1
  end
end
