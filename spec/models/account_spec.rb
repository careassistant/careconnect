# frozen_string_literal: true

require "rails_helper"

RSpec.describe Account, type: :model do
  describe "#current_tenant" do
    let!(:account) { create(:account) }

    it "returns the organization of the current affiliation" do
      expect(account.current_tenant).to eq(account.affiliations.first.organization)
    end

    context "when the account has multiple affiliations with different switched_at values" do
      let!(:recent_affiliation) { create(:affiliation, account: account, switched_at: 1.minute.from_now) }

      it "sets account_affiliation to the most recently switched affiliation" do
        expect(account.current_tenant.account_affiliation).to eq(recent_affiliation)
      end
    end
  end

  describe "#current_tenant_name" do
    let!(:account) { create(:account) }

    it "returns the tenant_name of the current organization" do
      expect(account.current_tenant_name).to eq(account.current_tenant.tenant_name)
    end
  end
end
