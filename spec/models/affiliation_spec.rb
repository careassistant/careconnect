# frozen_string_literal: true

require "rails_helper"

RSpec.describe Affiliation, type: :model do
  describe ".current" do
    let!(:account) { create(:account) }

    context "when switched_at is nil for all affiliations" do
      it "returns the affiliation with the lowest id" do
        expect(account.affiliations.current).to eq(account.affiliations.order(id: :asc).first)
      end
    end

    context "when affiliations have different switched_at values" do
      let!(:recent) { create(:affiliation, account: account, switched_at: 1.minute.from_now) }

      it "returns the affiliation with the most recent switched_at" do
        expect(account.affiliations.current).to eq(recent)
      end
    end
  end

  describe "#affiliated_organization" do
    let!(:account) { create(:account) }

    subject(:affiliation) { account.affiliations.first }

    it "returns the organization" do
      expect(affiliation.affiliated_organization).to eq(affiliation.organization)
    end

    it "assigns itself as account_affiliation on the organization" do
      org = affiliation.affiliated_organization
      expect(org.account_affiliation).to eq(affiliation)
    end
  end
end
