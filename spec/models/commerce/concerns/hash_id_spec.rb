# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::HashID, type: :model do
  # Commerce::Order is the canonical includer of this concern, so all
  # tests run through it against the real acme-test-01 tenant.

  let(:customer) { create(:customer_record) }
  let(:order)    { create(:commerce_order, customer: customer) }

  describe "#hashid" do
    it "starts with the string prefix 'O'" do
      expect(order.hashid).to start_with("O")
    end

    it "has a non-empty encoded portion after the prefix" do
      encoded_portion = order.hashid.sub(/\AO/, "")
      expect(encoded_portion).not_to be_empty
    end

    it "is deterministic — same order always returns the same value" do
      expect(order.hashid).to eq(order.hashid)
    end
  end

  describe ".find_by_hashid" do
    context "with a single hashid string" do
      it "round-trips: decodes back to the original order" do
        expect(Commerce::Order.find_by_hashid(order.hashid)).to eq(order)
      end
    end

    context "with an array of hashids" do
      let(:order_b) { create(:commerce_order, customer: customer) }

      it "returns all matching orders" do
        results = Commerce::Order.find_by_hashid([order.hashid, order_b.hashid])
        expect(results).to contain_exactly(order, order_b)
      end
    end
  end

  describe "uniqueness across records" do
    let(:other_order) { create(:commerce_order, customer: customer) }

    it "produces different hashids for different orders" do
      expect(order.hashid).not_to eq(other_order.hashid)
    end
  end
end
