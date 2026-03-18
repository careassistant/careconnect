# frozen_string_literal: true

require "rails_helper"

RSpec.describe Customer::Record, type: :model do
  describe "duplicate anonymous validation" do
    context "when an anonymous record with the same name already exists today" do
      let!(:existing) { create(:customer_record, name: "John", email: nil, msisdn: nil) }

      it "is invalid without a last name" do
        duplicate = build(:customer_record, name: "John", email: nil, msisdn: nil)
        expect(duplicate).not_to be_valid
        expect(duplicate.errors.added?(:last_name, :duplicate_anonymous)).to be(true)
      end

      it "is valid with a last name initial" do
        duplicate = build(:customer_record, name: "John D", email: nil, msisdn: nil)
        expect(duplicate).to be_valid
      end
    end

    context "when no anonymous record with the same name exists" do
      it "is valid without a last name" do
        record = build(:customer_record, name: "Jane", email: nil, msisdn: nil)
        expect(record).to be_valid
      end
    end

    context "when a record has email or msisdn" do
      let!(:existing) { create(:customer_record, name: "John", email: nil, msisdn: nil) }

      it "is valid even with a duplicate name" do
        duplicate = build(:customer_record, name: "John", email: "john@example.com", msisdn: nil)
        expect(duplicate).to be_valid
      end
    end
  end
end
