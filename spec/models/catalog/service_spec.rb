# frozen_string_literal: true

require "rails_helper"

RSpec.describe Catalog::Service, type: :model do
  subject(:service) { build(:catalog_service) }

  describe ".search" do
    it "matches by exact code" do
      target = create(:catalog_service)
      _other = create(:catalog_service)
      expect(described_class.search(target.code)).to include(target)
    end

    it "matches by case-insensitive partial name" do
      target = create(:catalog_service, name: "General Consultation")
      other  = create(:catalog_service, name: "Blood Test Panel")
      expect(described_class.search("consultation")).to include(target)
      expect(described_class.search("consultation")).not_to include(other)
    end

    it "returns none for empty query" do
      create(:catalog_service)
      expect(described_class.search("")).to be_empty
    end
  end

  describe "validations" do
    it { is_expected.to be_valid }

    it "rejects names shorter than 4 characters" do
      service.name = "abc"
      expect(service).not_to be_valid
      expect(service.errors[:name]).to be_present
    end

    it "allows blank name" do
      service.name = ""
      expect(service).to be_valid
    end

    it "rejects duplicate codes (case-insensitive)" do
      create(:catalog_service, code: "CONSULT-01")
      service.code = "consult-01"
      expect(service).not_to be_valid
      expect(service.errors[:code]).to be_present
    end
  end

  describe "enums" do
    it { is_expected.to define_enum_for(:status).with_values(available: 0, unavailable: 1) }

    it "defaults to available" do
      expect(service).to be_available
    end
  end

  describe "monetize" do
    it "monetizes price_cents" do
      service.price = Money.new(3000)
      expect(service.price).to eq(Money.new(3000))
    end
  end

  describe "soft delete (acts_as_paranoid)" do
    it "soft deletes the record" do
      service.save!
      service.destroy
      expect(described_class.unscoped.find_by(id: service.id)).to be_present
      expect(described_class.unscoped.find_by(id: service.id).deleted_at).to be_present
    end
  end
end
