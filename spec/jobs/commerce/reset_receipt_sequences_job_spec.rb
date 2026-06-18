# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::ResetReceiptSequencesJob do
  let(:org) { Organization.find_by!(tenant_name: "acme-test-01") }

  # Advance a sequence so its current value is meaningfully above 1 before the job runs.
  def advance_sequence(name, times: 3)
    times.times { ActiveRecord::Base.connection.select_value("SELECT nextval('#{name}')") }
  end

  before do
    allow(Organization).to receive(:find_each).and_yield(org)
    org.switch do
      advance_sequence("commerce_orders_receipt_numbers_seq")
      advance_sequence("commerce_invoices_receipt_numbers_seq")
    end
  end

  it "resets commerce_orders_receipt_numbers_seq to 1" do
    described_class.perform_now
    org.switch do
      val = ActiveRecord::Base.connection.select_value(
        "SELECT nextval('commerce_orders_receipt_numbers_seq')"
      ).to_i
      expect(val).to eq(1)
    end
  end

  it "resets commerce_invoices_receipt_numbers_seq to 1" do
    described_class.perform_now
    org.switch do
      val = ActiveRecord::Base.connection.select_value(
        "SELECT nextval('commerce_invoices_receipt_numbers_seq')"
      ).to_i
      expect(val).to eq(1)
    end
  end

  it "continues processing remaining organizations when one raises" do
    bad_org = instance_double(Organization, tenant_name: "bad-tenant")
    allow(bad_org).to receive(:switch).and_raise(RuntimeError, "boom")
    allow(Organization).to receive(:find_each).and_yield(bad_org).and_yield(org)

    expect { described_class.perform_now }.not_to raise_error

    org.switch do
      val = ActiveRecord::Base.connection.select_value(
        "SELECT nextval('commerce_orders_receipt_numbers_seq')"
      ).to_i
      expect(val).to eq(1)
    end
  end

  it "reports errors via Rails.error when a tenant reset fails" do
    allow(org).to receive(:switch).and_raise(RuntimeError, "tenant down")
    expect(Rails.error).to receive(:report).with(instance_of(RuntimeError), anything)
    described_class.perform_now
  end
end
