# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::Order, type: :model do
  subject(:order) { build(:commerce_order) }

  describe "validations" do
    it { is_expected.to be_valid }
  end

  describe "enums" do
    it do
      is_expected.to define_enum_for(:status).with_values(
        draft: "draft",
        pending: "pending",
        confirmed: "confirmed",
        in_progress: "in_progress",
        completed: "completed",
        cancelled: "cancelled",
        refunded: "refunded"
      ).backed_by_column_of_type(:string)
    end

    it "defaults to draft" do
      expect(order).to be_draft
    end
  end

  describe "#transition_to!" do
    before { order.save! }

    it "transitions through valid states" do
      order.transition_to!(:pending)
      expect(order).to be_pending

      order.transition_to!(:confirmed)
      expect(order).to be_confirmed
    end

    it "rejects invalid transitions" do
      expect { order.transition_to!(:completed) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(order.errors[:status]).to be_present
    end

    it "allows cancellation from most states" do
      order.transition_to!(:pending)
      order.transition_to!(:cancelled)
      expect(order).to be_cancelled
    end
  end

  describe "line_items totals" do
    before { order.save! }

    let!(:service_item) do
      create(:commerce_order_item, :service, order: order, unit_price: Money.new(5000), unit_qty: 2)
    end

    let!(:tax_item) do
      create(:commerce_order_item, :tax, order: order, unit_price: Money.new(500), unit_qty: 1)
    end

    let!(:discount_item) do
      create(:commerce_order_item, :discount, order: order, unit_price: Money.new(1000), unit_qty: 1)
    end

    before { order.reload }

    it "calculates subtotal from core kinds" do
      expect(order.line_items.subtotal).to eq(service_item.signed_amount)
    end

    it "calculates adjustments_total from adjustment kinds" do
      expected = tax_item.signed_amount + discount_item.signed_amount
      expect(order.line_items.adjustments_total).to eq(expected)
    end

    it "calculates total as subtotal + adjustments" do
      expect(order.line_items.total).to eq(order.line_items.subtotal + order.line_items.adjustments_total)
    end

    it "calculates total_taxes" do
      expect(order.line_items.total_taxes).to eq(tax_item.signed_amount)
    end

    it "calculates total_discounts" do
      expect(order.line_items.total_discounts).to eq(discount_item.signed_amount)
    end
  end
end
