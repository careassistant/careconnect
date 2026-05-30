# frozen_string_literal: true

require "rails_helper"

RSpec.describe Catalog::ProductPolicy, type: :model do
  let(:product) { build(:catalog_product) }

  def policy_for(account)
    described_class.new(product, user: account)
  end

  def make_admin(account)
    account.affiliations.first.roles.set!(:admin)
    account
  end

  context "when user has no roles" do
    let(:account) { create(:account) }

    it "permits index" do
      expect(policy_for(account).index?).to be true
    end

    it "permits show" do
      expect(policy_for(account).show?).to be true
    end

    it "denies create" do
      expect(policy_for(account).create?).to be false
    end

    it "denies update" do
      expect(policy_for(account).update?).to be false
    end

    it "denies destroy" do
      expect(policy_for(account).destroy?).to be false
    end
  end

  context "when user is admin" do
    let(:account) { make_admin(create(:account)) }

    it "permits create" do
      expect(policy_for(account).create?).to be true
    end

    it "permits update" do
      expect(policy_for(account).update?).to be true
    end

    it "permits destroy" do
      expect(policy_for(account).destroy?).to be true
    end
  end
end
