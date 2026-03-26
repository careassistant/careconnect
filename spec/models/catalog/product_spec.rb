# frozen_string_literal: true

require "rails_helper"

RSpec.describe Catalog::Product, type: :model do
  subject(:product) { build(:catalog_product) }

  describe "validations" do
    it { is_expected.to be_valid }

    it "rejects names shorter than 4 characters" do
      product.name = "abc"
      expect(product).not_to be_valid
      expect(product.errors[:name]).to be_present
    end

    it "allows blank name" do
      product.name = ""
      expect(product).to be_valid
    end

    it "rejects duplicate codes (case-insensitive)" do
      create(:catalog_product, code: "WIDGET-01")
      product.code = "widget-01"
      expect(product).not_to be_valid
      expect(product.errors[:code]).to be_present
    end
  end

  describe "enums" do
    it { is_expected.to define_enum_for(:status).with_values(available: 0, out_of_stock: 1) }

    it "defaults to available" do
      expect(product).to be_available
    end
  end

  describe "monetize" do
    it "monetizes price_cents" do
      product.price = Money.new(2500)
      expect(product.price).to eq(Money.new(2500))
    end
  end

  describe "soft delete (acts_as_paranoid)" do
    it "soft deletes the record" do
      product.save!
      product.destroy
      expect(described_class.unscoped.find_by(id: product.id)).to be_present
      expect(described_class.unscoped.find_by(id: product.id).deleted_at).to be_present
    end
  end
end
