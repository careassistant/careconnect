# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Agents::UpdateCustomerAgent do
  let!(:juan) { create(:customer_record, name: "Juan Dela Cruz", email: "old@example.com") }

  describe "#advance — :resolving → :confirming (happy path by code)" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_update_fields)
        .and_return(customer_code: juan.code, attribute: "email", value: "new@example.com")
    end

    it "resolves the customer and asks for confirmation" do
      result = described_class.new.advance("update #{juan.code} email to new@example.com")
      expect(result[:reply]).to include("Juan Dela Cruz", "email", "new@example.com")
      expect(result[:agent_state][:state]).to eq(:confirming)
    end
  end

  describe "#advance — :confirming with yes" do
    let(:state) do
      {
        state:       :confirming,
        collected:   { customer_code: juan.code, attribute: "email", value: "new@example.com" },
        customer:    { id: juan.id, code: juan.code, full_name: juan.full_name },
        attr_column: :email
      }
    end

    it "returns the update_customer action" do
      result = described_class.new(state).advance("yes")
      expect(result[:action]).to eq(:update_customer)
      expect(result[:params]).to include(code: juan.code, email: "new@example.com")
      expect(result[:done]).to be true
    end
  end

  describe "#advance — unknown attribute" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_update_fields)
        .and_return(customer_code: juan.code, attribute: "favorite_color", value: "blue")
    end

    it "raises NeedsClarification" do
      expect {
        described_class.new.advance("update #{juan.code} favorite_color to blue")
      }.to raise_error(Assistant::NeedsClarification, /name.+email.+phone/i)
    end
  end

  describe "#advance — customer not found by code" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_update_fields)
        .and_return(customer_code: "C-DOESNOTEXIST", attribute: "email", value: "x@y.com")
    end

    it "raises NeedsClarification" do
      expect {
        described_class.new.advance("update C-DOESNOTEXIST email to x@y.com")
      }.to raise_error(Assistant::NeedsClarification, /code/i)
    end
  end

  describe "#advance — ambiguous name match" do
    before do
      create(:customer_record, name: "Juan Reyes")
      allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_update_fields)
        .and_return(customer_name: "Juan", attribute: "email", value: "x@y.com")
    end

    it "raises NeedsClarification listing candidates" do
      expect {
        described_class.new.advance("update Juan email to x@y.com")
      }.to raise_error(Assistant::NeedsClarification, /which one/i)
    end
  end
end
