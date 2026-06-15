# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::GuaranteeReconciliationJob do
  let(:organization) { Organization.find_by!(tenant_name: Apartment::Tenant.current) }
  let(:date) { Date.new(2026, 6, 14) }

  before { organization.update_columns(last_reconciled_on: nil) }

  describe "#perform" do
    context "when reconciliation succeeds" do
      before { allow(Commerce::GuaranteeReconciliation).to receive(:call) }

      it "calls reconciliation with the given date" do
        expect(Commerce::GuaranteeReconciliation).to receive(:call).with(date: date)
        described_class.perform_now(date: date)
      end

      it "sets last_reconciled_on to the given date" do
        described_class.perform_now(date: date)
        expect(organization.reload.last_reconciled_on).to eq(date)
      end
    end

    context "when GuaranteeReconciliation.call raises" do
      before { allow(Commerce::GuaranteeReconciliation).to receive(:call).and_raise("boom") }

      it "does not set last_reconciled_on" do
        described_class.perform_now(date: date)
        expect(organization.reload.last_reconciled_on).to be_nil
      end

      it "reports the error to Rails.error" do
        expect(Rails.error).to receive(:report).with(instance_of(RuntimeError))
        described_class.perform_now(date: date)
      end

      it "does not re-raise" do
        expect { described_class.perform_now(date: date) }.not_to raise_error
      end
    end
  end
end
