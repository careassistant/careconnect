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

  describe "#last_name_required?" do
    it "always returns false" do
      expect(build(:customer_record).last_name_required?).to be(false)
    end
  end

  describe "#duplicate_anonymous?" do
    it "returns true when anonymous and a same-name anonymous record exists today" do
      create(:customer_record, :fixed_code, name: "Ana", email: nil, msisdn: nil)
      record = build(:customer_record, name: "Ana", email: nil, msisdn: nil)
      expect(record.duplicate_anonymous?).to be(true)
    end

    it "returns false when anonymous but no same-name record exists today" do
      record = build(:customer_record, name: "Bea", email: nil, msisdn: nil)
      expect(record.duplicate_anonymous?).to be(false)
    end

    it "returns false when the record has an email (not anonymous)" do
      create(:customer_record, :fixed_code, name: "Cris", email: nil, msisdn: nil)
      record = build(:customer_record, name: "Cris", email: "cris@example.com", msisdn: nil)
      expect(record.duplicate_anonymous?).to be(false)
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

  describe "#to_string_hash_chat" do
    subject(:hash) { record.to_string_hash_chat }

    let(:record) { create(:customer_record, :fixed_code, name: "Maria Santos") }

    it "includes id (hashid)" do
      expect(hash).to include("id" => record.hashid)
    end

    it "includes name" do
      expect(hash).to include("name" => "Maria Santos")
    end

    it "includes created_at" do
      expect(hash.keys).to include("created_at")
    end

    it "includes bookings when the customer has booked events" do
      create(:calendar_event, customer: record, starts_at: 1.hour.from_now, ends_at: 2.hours.from_now)
      expect(hash.keys).to include("bookings")
    end

    it "does not include sensitive fields like email or msisdn" do
      expect(hash.keys).not_to include("email", "msisdn")
    end
  end

  describe "#to_string_hash_event" do
    subject(:hash) { record.to_string_hash_event }

    let(:record) { create(:customer_record, :fixed_code, name: "Jose Rizal") }

    it "includes id (hashid)" do
      expect(hash).to include("id" => record.hashid)
    end

    it "includes the full name value" do
      # locale: true translates attribute keys; verify the name value is present
      expect(hash.values).to include(record.full_name)
    end

    it "does not include sensitive fields like email or msisdn" do
      expect(hash.values).not_to include(record.email, record.msisdn)
    end
  end
end
