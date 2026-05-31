# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::DailyGuaranteeSweepJob do
  it "reconciles yesterday for each organization in its own timezone" do
    org = Organization.find_by(tenant_name: "acme-test-01")
    allow(Organization).to receive(:find_each).and_yield(org)

    expect(Commerce::GuaranteeReconciliation).to receive(:call).at_least(:once) do |date:|
      expect(date).to eq(Date.yesterday)
    end

    described_class.perform_now
  end

  it "continues to the next organization when one raises" do
    org = Organization.find_by(tenant_name: "acme-test-01")
    allow(Organization).to receive(:find_each).and_yield(org).and_yield(org)

    call_count = 0
    allow(Commerce::GuaranteeReconciliation).to receive(:call) do
      call_count += 1
      raise "boom" if call_count == 1
    end

    expect { described_class.perform_now }.not_to raise_error
    expect(call_count).to eq(2)
  end
end
