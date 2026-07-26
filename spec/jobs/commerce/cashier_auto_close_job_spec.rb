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

  it "does not enqueue guarantee reconciliation for the day just started" do
    create(:commerce_cashier, state: :open) # the only open cashier

    travel_to(manila_midnight) do
      expect { described_class.perform_now }
        .not_to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
    end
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

    expect(call_count).to eq(2)
  end

  it "closes the other cashiers in the same org when one cashier's close raises" do
    # find_each processes in id order, so the failing cashier must be created
    # first to prove the surviving one (processed after it) still gets closed.
    failing   = create(:commerce_cashier, state: :open)
    surviving = create(:commerce_cashier, state: :open)
    allow(Commerce::CashierCheckout).to receive(:call).and_call_original
    allow(Commerce::CashierCheckout).to receive(:call).with(cashier: failing, auto: true).and_raise("boom")

    travel_to(manila_midnight) do
      expect { described_class.perform_now }.not_to raise_error
    end

    expect(surviving.reload).to be_closed
    expect(failing.reload).to be_open
  end
end
