# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::Cashier, type: :model do
  subject(:cashier) { build(:commerce_cashier) }

  describe "validations" do
    it { is_expected.to be_valid }
  end

  describe "enums" do
    it do
      is_expected.to define_enum_for(:state).with_values(
        open: "open",
        closed: "closed"
      ).backed_by_column_of_type(:string)
    end

    it "defaults to open" do
      expect(cashier).to be_open
    end
  end

  describe "#invoices_total" do
    let(:cashier) { create(:commerce_cashier) }

    it "returns zero when no paid invoices" do
      expect(cashier.invoices_total).to eq(Money.new(0, "PHP"))
    end

    it "sums total_cents of paid invoices" do
      create(:commerce_invoice, :paid, cashier: cashier, total_cents: 50_000)
      create(:commerce_invoice, :paid, cashier: cashier, total_cents: 30_000)
      expect(cashier.invoices_total).to eq(Money.new(80_000, "PHP"))
    end

    it "excludes non-paid invoices" do
      create(:commerce_invoice, :issued, cashier: cashier, total_cents: 50_000)
      expect(cashier.invoices_total).to eq(Money.new(0, "PHP"))
    end
  end

  describe "#orders_total" do
    let(:cashier) { create(:commerce_cashier) }

    it "returns zero when no completed orders" do
      expect(cashier.orders_total).to eq(Money.new(0, "PHP"))
    end

    it "sums total_cents of completed orders" do
      create(:commerce_order, cashier: cashier).update_columns(status: "completed", total_cents: 50_000)
      create(:commerce_order, cashier: cashier).update_columns(status: "completed", total_cents: 30_000)
      expect(cashier.orders_total).to eq(Money.new(80_000, "PHP"))
    end

    it "excludes non-completed orders" do
      create(:commerce_order, cashier: cashier).update_columns(total_cents: 50_000) # draft
      expect(cashier.orders_total).to eq(Money.new(0, "PHP"))
    end
  end
end
