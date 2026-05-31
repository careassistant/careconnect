# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::GuaranteeReconciliationJob do
  it "runs reconciliation for the given date" do
    expect(Commerce::GuaranteeReconciliation).to receive(:call).with(date: Date.new(2026, 5, 31))
    described_class.perform_now(date: Date.new(2026, 5, 31))
  end
end
