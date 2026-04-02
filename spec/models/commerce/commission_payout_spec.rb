# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::CommissionPayout, type: :model do
  subject(:payout) { build(:commerce_commission_payout) }

  describe "validations" do
    it { is_expected.to be_valid }

    it "rejects zero amount" do
      payout.amount_cents = 0
      expect(payout).not_to be_valid
      expect(payout.errors[:amount]).to be_present
    end

    it "rejects negative amount" do
      payout.amount_cents = -100
      expect(payout).not_to be_valid
    end

    it "rejects amount exceeding commission remaining balance" do
      commission = create(:commerce_commission, commission_amount_cents: 10_000, tip_amount_cents: 0)
      payout     = build(:commerce_commission_payout, commission: commission, amount_cents: 20_000)
      expect(payout).not_to be_valid
      expect(payout.errors[:amount]).to be_present
    end

    it "allows amount equal to remaining balance" do
      commission = create(:commerce_commission, commission_amount_cents: 15_000, tip_amount_cents: 0)
      payout     = build(:commerce_commission_payout, commission: commission, amount_cents: 15_000)
      expect(payout).to be_valid
    end
  end

  describe "after_create" do
    let(:commission) { create(:commerce_commission, commission_amount_cents: 15_000, tip_amount_cents: 0) }

    it "recalculates commission payment status after creation" do
      create(:commerce_commission_payout, commission: commission, amount_cents: 15_000)
      expect(commission.reload).to be_paid
    end

    it "sets commission to partially_paid on partial coverage" do
      create(:commerce_commission_payout, commission: commission, amount_cents: 5_000)
      expect(commission.reload).to be_partially_paid
    end
  end
end
