# frozen_string_literal: true

require "rails_helper"

RSpec.describe Organization, type: :model do
  describe "#hashid_salt" do
    subject(:org) { build(:organization) }

    let(:secret) { Rails.application.secret_key_base }

    it "returns a string concatenating tenant_name, secret_key_base, and value" do
      expect(org.hashid_salt("my_value")).to eq("#{org.tenant_name}#{secret}my_value")
    end

    it "returns a String" do
      expect(org.hashid_salt("x")).to be_a(String)
    end

    context "when two organizations have different tenant_names" do
      let(:org_a) { build(:organization, tenant_name: "acme-test-01") }
      let(:org_b) { build(:organization, name: "Beta Corp", tenant_name: "beta-corp-01") }

      it "produces different salts for the same value" do
        expect(org_a.hashid_salt("same")).not_to eq(org_b.hashid_salt("same"))
      end
    end

    context "when the same organization uses different values" do
      it "produces different salts" do
        expect(org.hashid_salt("alpha")).not_to eq(org.hashid_salt("beta"))
      end
    end
  end

  describe "#care_connect_v2?" do
    it "defaults to false" do
      expect(build(:organization).care_connect_v2?).to eq(false)
    end

    it "is true when the flag is set" do
      org = build(:organization, care_connect_v2_enabled: true)
      expect(org.care_connect_v2?).to eq(true)
    end
  end
end
