# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BroadcastOnSubscribeJob, type: :job do
  let(:account) { create(:account) }

  before do
    Current.account = account
    Current.organization = Organization.current
  end

  after { Current.reset }

  it "includes the organization currency" do
    expect_any_instance_of(described_class).to receive(:broadcast_to) do |_job, _tenant, payload|
      expect(payload[:currency]).to eq(Organization.current.currency)
    end
    described_class.new.perform
  end

  it "includes the open cashier when one exists" do
    create(:commerce_cashier, account: account)
    expect_any_instance_of(described_class).to receive(:broadcast_to) do |_job, _tenant, payload|
      expect(payload[:cashier]).to include("state" => "open")
    end
    described_class.new.perform
  end
end
