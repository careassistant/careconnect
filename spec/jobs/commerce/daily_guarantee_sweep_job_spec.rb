# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::DailyGuaranteeSweepJob do
  let(:org) { Organization.find_by!(tenant_name: "acme-test-01") }

  # 01:00 Asia/Manila = 17:00 UTC previous day
  let(:manila_1am) { Time.find_zone("Asia/Manila").local(2026, 6, 15, 1, 0, 0) }
  let(:manila_3am) { Time.find_zone("Asia/Manila").local(2026, 6, 15, 3, 0, 0) }

  before do
    org.update_columns(timezone: "Asia/Manila", last_reconciled_on: nil)
    allow(Organization).to receive(:find_each).and_yield(org)
  end

  it "enqueues GuaranteeReconciliationJob when hour is 1 and guard is unset" do
    travel_to(manila_1am) do
      expect { described_class.perform_now }
        .to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
        .with(date: Date.yesterday)
    end
  end

  it "does not enqueue when hour is not 1 in org timezone" do
    travel_to(manila_3am) do
      expect { described_class.perform_now }
        .not_to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
    end
  end

  it "does not enqueue when last_reconciled_on is already today in org timezone" do
    travel_to(manila_1am) do
      org.update_columns(last_reconciled_on: Date.yesterday)
      expect { described_class.perform_now }
        .not_to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
    end
  end

  it "continues processing remaining organizations when one raises" do
    allow(Organization).to receive(:find_each).and_yield(org).and_yield(org)
    call_count = 0
    allow(Commerce::GuaranteeReconciliationJob).to receive(:perform_later) do
      call_count += 1
      raise "boom" if call_count == 1
    end

    travel_to(manila_1am) do
      expect { described_class.perform_now }.not_to raise_error
    end

    expect(call_count).to eq(2)
  end
end
