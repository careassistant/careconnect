# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::UpdateCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class.trusted?).to be false }
  end

  describe "#execute" do
    let!(:john) { create(:customer_record, name: "John Smith") }

    it "updates the full_name and returns changed_fields" do
      result = described_class.new.execute(customer_code: john.code, full_name: "John Doe")
      expect(result[:changed_fields]).to include("full_name")
      expect(john.reload.full_name).to eq("John Doe")
    end

    it "updates msisdn when phone provided" do
      described_class.new.execute(customer_code: john.code, phone: "+639179999999")
      expect(john.reload.msisdn).to eq("+639179999999")
    end

    it "updates email when email provided" do
      described_class.new.execute(customer_code: john.code, email: "jd@example.com")
      expect(john.reload.email).to eq("jd@example.com")
    end

    it "returns not_found for unknown customer_code" do
      result = described_class.new.execute(customer_code: "CZZZZZ", full_name: "anything")
      expect(result).to include(error: "not_found")
    end

    it "returns no_changes when nothing supplied" do
      result = described_class.new.execute(customer_code: john.code)
      expect(result).to include(error: "no_changes")
    end
  end
end
