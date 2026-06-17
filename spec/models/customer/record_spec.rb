# frozen_string_literal: true

require "rails_helper"

RSpec.describe Customer::Record, type: :model do
  describe ".search" do
    it "matches by exact code" do
      target = create(:customer_record, :fixed_code)
      _other = create(:customer_record, :fixed_code)
      expect(described_class.search(target.code)).to include(target)
    end

    it "matches by case-insensitive partial name" do
      target = create(:customer_record, :fixed_code, name: "Juan Dela Cruz")
      other  = create(:customer_record, :fixed_code, name: "Maria Santos")
      expect(described_class.search("juan")).to include(target)
      expect(described_class.search("juan")).not_to include(other)
    end

    it "returns none for empty query" do
      create(:customer_record, :fixed_code)
      expect(described_class.search("")).to be_empty
    end
  end

  describe ".anonymous scope" do
    it "includes records with no email and no msisdn created today" do
      record = create(:customer_record, :fixed_code, email: nil, msisdn: nil)
      expect(described_class.anonymous).to include(record)
    end

    it "excludes records that have an email" do
      record = create(:customer_record, :fixed_code, msisdn: nil)
      expect(described_class.anonymous).not_to include(record)
    end

    it "excludes records that have an msisdn" do
      record = create(:customer_record, :fixed_code, email: nil)
      expect(described_class.anonymous).not_to include(record)
    end

    it "includes anonymous records created on a previous day" do
      record = travel_to(1.day.ago) { create(:customer_record, :fixed_code, email: nil, msisdn: nil) }
      expect(described_class.anonymous).to include(record)
    end
  end

  describe ".today" do
    it "includes records created today" do
      record = create(:customer_record, :fixed_code)
      expect(described_class.today).to include(record)
    end

    it "excludes records created on a previous day" do
      record = travel_to(1.day.ago) { create(:customer_record, :fixed_code) }
      expect(described_class.today).not_to include(record)
    end
  end

  describe ".identified scope" do
    it "includes records with an email" do
      record = create(:customer_record, :fixed_code, msisdn: nil)
      expect(described_class.identified).to include(record)
    end

    it "includes records with an msisdn" do
      record = create(:customer_record, :fixed_code, email: nil)
      expect(described_class.identified).to include(record)
    end

    it "includes records with both email and msisdn" do
      record = create(:customer_record, :fixed_code)
      expect(described_class.identified).to include(record)
    end

    it "excludes anonymous records" do
      record = create(:customer_record, :fixed_code, email: nil, msisdn: nil)
      expect(described_class.identified).not_to include(record)
    end
  end

  describe ".similar_first_name scope" do
    it "matches by exact first name" do
      record = create(:customer_record, :fixed_code, name: "Maria Santos")
      expect(described_class.similar_first_name("Maria")).to include(record)
    end

    it "matches case-insensitively" do
      record = create(:customer_record, :fixed_code, name: "Maria Santos")
      expect(described_class.similar_first_name("maria")).to include(record)
      expect(described_class.similar_first_name("MARIA")).to include(record)
    end

    it "does not match a different first name" do
      record = create(:customer_record, :fixed_code, name: "Maria Santos")
      expect(described_class.similar_first_name("Juan")).not_to include(record)
    end
  end

  describe "#anonymous?" do
    it "returns true when both email and msisdn are blank" do
      record = build(:customer_record, email: nil, msisdn: nil)
      expect(record.anonymous?).to be(true)
    end

    it "returns false when email is present" do
      record = build(:customer_record, msisdn: nil)
      expect(record.anonymous?).to be(false)
    end

    it "returns false when msisdn is present" do
      record = build(:customer_record, email: nil)
      expect(record.anonymous?).to be(false)
    end

    it "returns false when both email and msisdn are present" do
      record = build(:customer_record)
      expect(record.anonymous?).to be(false)
    end
  end

  describe "#bookings" do
    it "delegates to the booked_events association" do
      record = create(:customer_record, :fixed_code)
      expect(record.bookings).to eq(record.booked_events)
    end
  end

  describe "#flag_anonymous" do
    it "returns today's date param when the record is anonymous" do
      record = build(:customer_record, email: nil, msisdn: nil)
      expect(record.flag_anonymous).to eq(Date.today.to_param)
    end

    it "returns 0 when the record has an email" do
      record = build(:customer_record, email: "a@example.com", msisdn: nil)
      expect(record.flag_anonymous).to eq(0)
    end

    it "returns 0 when the record has a msisdn" do
      record = build(:customer_record, email: nil, msisdn: "+639171234567")
      expect(record.flag_anonymous).to eq(0)
    end
  end

  describe "#hashid" do
    it "equals the code attribute" do
      record = create(:customer_record, :fixed_code)
      expect(record.hashid).to eq(record.code)
    end
  end

  describe "email validation" do
    it "is valid with a properly formatted email" do
      record = build(:customer_record, email: "valid@example.com")
      expect(record).to be_valid
    end

    it "is invalid with a malformed email" do
      record = build(:customer_record, email: "not-an-email")
      expect(record).not_to be_valid
      expect(record.errors[:email]).to be_present
    end

    it "is invalid when email is shorter than 6 characters" do
      record = build(:customer_record, email: "a@b.c")
      expect(record).not_to be_valid
      expect(record.errors[:email]).to be_present
    end

    it "is valid when email is blank" do
      record = build(:customer_record, email: nil, msisdn: "+639171234567")
      expect(record).to be_valid
    end
  end

  describe "msisdn validation" do
    it "is valid with a proper mobile number" do
      record = build(:customer_record, msisdn: "+639171234567")
      expect(record).to be_valid
    end

    it "is invalid with a non-phone-number string" do
      record = build(:customer_record, msisdn: "not-a-number")
      expect(record).not_to be_valid
      expect(record.errors[:msisdn]).to be_present
    end

    it "is invalid when msisdn is shorter than 6 characters" do
      record = build(:customer_record, msisdn: "12345")
      expect(record).not_to be_valid
      expect(record.errors[:msisdn]).to be_present
    end

    it "is valid when msisdn is blank" do
      record = build(:customer_record, email: "valid@example.com", msisdn: nil)
      expect(record).to be_valid
    end
  end

  describe "duplicate anonymous validation" do
    context "when an anonymous record with the same name already exists today" do
      let!(:existing) { create(:customer_record, :fixed_code, name: "John", email: nil, msisdn: nil) }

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

    context "when an anonymous record with the same name exists in different case" do
      let!(:existing) { create(:customer_record, :fixed_code, name: "john", email: nil, msisdn: nil) }

      it "is invalid for uppercase variant without a last name" do
        duplicate = build(:customer_record, name: "JOHN", email: nil, msisdn: nil)
        expect(duplicate).not_to be_valid
        expect(duplicate.errors.added?(:last_name, :duplicate_anonymous)).to be(true)
      end

      it "is invalid for mixed case variant without a last name" do
        duplicate = build(:customer_record, name: "John", email: nil, msisdn: nil)
        expect(duplicate).not_to be_valid
        expect(duplicate.errors.added?(:last_name, :duplicate_anonymous)).to be(true)
      end
    end

    context "when a record has email or msisdn" do
      let!(:existing) { create(:customer_record, :fixed_code, name: "John", email: nil, msisdn: nil) }

      it "is valid even with a duplicate name" do
        duplicate = build(:customer_record, name: "John", email: "john@example.com", msisdn: nil)
        expect(duplicate).to be_valid
      end
    end
  end
end
