# frozen_string_literal: true

require "rails_helper"

RSpec.describe Identity, type: :model do
  describe "webauthn medium" do
    it "is a valid medium value" do
      identity = build(:identity, :webauthn)
      expect(identity.medium).to eq("webauthn")
    end

    it "validates presence of public_key" do
      identity = build(:identity, :webauthn, public_key: nil)
      expect(identity).not_to be_valid
      expect(identity.errors[:public_key]).to be_present
    end

    it "validates presence of sign_count" do
      identity = build(:identity, :webauthn, sign_count: nil)
      expect(identity).not_to be_valid
      expect(identity.errors[:sign_count]).to be_present
    end

    it "validates sign_count is a non-negative integer" do
      identity = build(:identity, :webauthn, sign_count: -1)
      expect(identity).not_to be_valid
      expect(identity.errors[:sign_count]).to be_present
    end

    it "defaults sign_count to 0" do
      account  = create(:account)
      identity = account.identities.create!(
        medium: :webauthn,
        identifier: "cred_#{SecureRandom.hex(8)}",
        public_key: "fake_pubkey"
      )
      expect(identity.sign_count).to eq(0)
    end

    it "enforces uniqueness of [medium, identifier] at the database level" do
      account   = create(:account)
      create(:identity, :webauthn, user: account, identifier: "same_cred_id")
      duplicate = build(:identity, :webauthn, user: account, identifier: "same_cred_id")
      expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "does not require public_key on non-webauthn identities" do
      identity = build(
        :identity,
        :webauthn,
        medium: :messenger,
        identifier: "psid_123",
        public_key: nil,
        sign_count: nil
      )
      expect(identity).to be_valid
    end

    it "webauthn_id scope excludes non-webauthn identities" do
      account = create(:account)
      create(:identity, :webauthn, user: account)
      create(:identity, medium: :messenger, identifier: "psid_123", user: account)
      expect(Identity.webauthn_id.count).to eq(1)
    end
  end
end
