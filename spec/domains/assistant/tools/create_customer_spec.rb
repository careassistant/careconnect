# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::CreateCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class < RubyLLM::Tool).to be true }
    it { expect(described_class.trusted?).to be true }
  end

  describe "#execute" do
    context "with full_name only" do
      it "creates a Customer::Record" do
        expect do
          described_class.new.execute(full_name: "Jane Doe")
        end.to change(Customer::Record, :count).by(1)
      end

      it "returns the new customer's code + summary" do
        result = described_class.new.execute(full_name: "Jane Doe")
        expect(result[:code]).to be_a(String)
        expect(result[:summary]).to match(/Jane Doe/)
      end
    end

    context "with full_name + phone" do
      it "creates the customer and sets msisdn" do
        result   = described_class.new.execute(full_name: "Jane Doe", phone: "+639171234567")
        customer = Customer::Record.last
        expect(customer.msisdn).to eq("+639171234567")
        expect(result[:code]).to be_a(String)
      end
    end

    context "with a duplicate name + phone" do
      let!(:existing) { create(:customer_record, name: "Jane Doe", msisdn: "+639171234567") }

      it "returns a duplicate error with the existing customer's code" do
        result = described_class.new.execute(full_name: "Jane Doe", phone: "+639171234567")
        expect(result).to include(error: "duplicate")
        expect(result[:existing][:code]).to eq(existing.code)
      end
    end
  end
end
