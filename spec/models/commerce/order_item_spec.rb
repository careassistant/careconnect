# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::OrderItem, type: :model do
  subject(:item) { build(:commerce_order_item) }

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
        service: "service",
        product: "product",
        discount: "discount",
        surcharge: "surcharge",
        tax: "tax",
        tip: "tip",
        fee: "fee",
        penalty: "penalty",
        voucher: "voucher"
      ).backed_by_column_of_type(:string)
    end

    it do
      is_expected.to define_enum_for(:direction)
        .with_values(credit: "credit", debit: "debit")
        .backed_by_column_of_type(:string)
    end

    it do
      is_expected.to define_enum_for(:amount_type)
        .with_values(fixed: "fixed", percentage: "percentage")
        .backed_by_column_of_type(:string)
    end
  end

  describe "#amount" do
    it "calculates fixed amount as unit_price * unit_qty" do
      item.amount_type = :fixed
      item.unit_price = Money.new(500)
      item.unit_qty = 3
      expect(item.amount).to eq(Money.new(1500))
    end

    it "calculates percentage amount as base_amount * unit_price rate" do
      item.amount_type = :percentage
      item.base_amount = Money.new(10_000)
      item.unit_price = Money.new(12) # 12%
      expect(item.amount).to eq(Money.new(10_000) * 0.12)
    end
  end

  describe "#signed_amount" do
    before do
      item.unit_price = Money.new(1000)
      item.unit_qty = 1
    end

    it "returns positive for debit" do
      item.direction = :debit
      expect(item.signed_amount).to be_positive
    end

    it "returns negative for credit" do
      item.direction = :credit
      expect(item.signed_amount).to be_negative
    end
  end

  describe "#core_kind?" do
    it "returns true for service" do
      item.kind = :service
      expect(item).to be_core_kind
    end

    it "returns true for product" do
      item.kind = :product
      expect(item).to be_core_kind
    end

    it "returns false for tax" do
      item.kind = :tax
      expect(item).not_to be_core_kind
    end
  end

  describe "#adjustment_kind?" do
    %w[discount surcharge tax tip fee penalty voucher].each do |kind|
      it "returns true for #{kind}" do
        item.kind = kind
        expect(item).to be_adjustment_kind
      end
    end

    it "returns false for service" do
      item.kind = :service
      expect(item).not_to be_adjustment_kind
    end
  end

  describe "#percentage_display" do
    it "returns formatted percentage" do
      item.amount_type = :percentage
      item.unit_price = Money.new(12)
      expect(item.percentage_display).to eq("12%")
    end

    it "returns nil for fixed" do
      item.amount_type = :fixed
      expect(item.percentage_display).to be_nil
    end
  end
end
