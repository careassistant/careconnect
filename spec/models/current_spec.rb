# frozen_string_literal: true

require "rails_helper"

RSpec.describe Current, type: :model do
  let(:account) { create(:account) }

  after { described_class.reset }

  describe ".cashier" do
    it "derives the open cashier for the current account" do
      cashier = create(:commerce_cashier, account: account)
      described_class.account = account
      expect(described_class.cashier).to eq(cashier)
    end

    it "is nil when the account has no open cashier" do
      described_class.account = account
      expect(described_class.cashier).to be_nil
    end

    it "is nil when no account is set" do
      expect(described_class.cashier).to be_nil
    end

    it "returns an explicitly assigned cashier without deriving" do
      cashier = create(:commerce_cashier, account: account)
      described_class.cashier = cashier
      expect(described_class.cashier).to eq(cashier)
    end
  end
end
