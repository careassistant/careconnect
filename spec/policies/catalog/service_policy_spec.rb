# frozen_string_literal: true

require "rails_helper"

RSpec.describe Catalog::ServicePolicy, type: :model do
  let(:service) { build(:catalog_service) }

  def policy_for(account)
    described_class.new(service, user: account)
  end

  def make_admin(account)
    account.affiliations.first.roles.set!(:admin)
    account
  end

  def make_owner(account)
    account.affiliations.first.roles.set!(:owner)
    account
  end

  context "when user has no roles (plain user)" do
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

  context "when user is owner" do
    let(:account) { make_owner(create(:account)) }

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
