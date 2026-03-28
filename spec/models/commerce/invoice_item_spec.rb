# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::InvoiceItem, type: :model do
  subject(:item) { build(:commerce_invoice_item) }

  describe "validations" do
    it { is_expected.to be_valid }

    it "requires description" do
      item.description = nil
      expect(item).not_to be_valid
      expect(item.errors[:description]).to be_present
    end
  end

  describe "enums" do
    it do
      is_expected.to define_enum_for(:kind).with_values(
        core: "core",
        charges: "charges",
        gratuity: "gratuity",
        deduction: "deduction",
        commission: "commission"
      ).backed_by_column_of_type(:string)
    end

    it do
      is_expected.to define_enum_for(:direction).with_values(
        debit: "debit",
        credit: "credit"
      ).backed_by_column_of_type(:string)
    end
  end

  describe "#signed_amount" do
    it "returns positive for debit items" do
      item.direction    = :debit
      item.amount_cents = 10_000
      expect(item.signed_amount).to eq(Money.new(10_000, "PHP"))
    end

    it "returns negative for credit items" do
      item.direction    = :credit
      item.amount_cents = 10_000
      expect(item.signed_amount).to eq(Money.new(-10_000, "PHP"))
    end
  end

  describe "default direction (before_validation)" do
    it "defaults core to debit" do
      item = build(:commerce_invoice_item, :core)
      item.valid?
      expect(item.direction).to eq("debit")
    end

    it "defaults deduction to credit" do
      item = build(:commerce_invoice_item, :deduction)
      item.valid?
      expect(item.direction).to eq("credit")
    end

    it "defaults gratuity to debit" do
      item = build(:commerce_invoice_item, :gratuity)
      item.valid?
      expect(item.direction).to eq("debit")
    end

    it "defaults charges to debit" do
      item = build(:commerce_invoice_item, :charges)
      item.valid?
      expect(item.direction).to eq("debit")
    end

    it "defaults commission to debit" do
      item = build(:commerce_invoice_item, :commission)
      item.valid?
      expect(item.direction).to eq("debit")
    end

    it "does not override an explicitly set direction" do
      item = build(:commerce_invoice_item, :core, direction: :credit)
      item.valid?
      expect(item.direction).to eq("credit")
    end
  end
end
