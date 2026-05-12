# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::FieldExtractor do
  describe ".extract_session_fields (VCR — record manually)" do
    it "extracts customer_name, service_names, provider_name",
      vcr: {cassette_name: "assistant/ai/field_extractor/session"} do
      result = described_class.extract_session_fields(
        "start a haircut session for Juan Dela Cruz to John"
      )
      expect(result[:customer_name]).to match(/juan/i)
      expect(result[:service_names]).to be_an(Array)
      expect(result[:service_names].map(&:downcase)).to include(match(/haircut/))
      expect(result[:provider_name]).to match(/john/i)
    end
  end

  describe ".extract_customer_fields (VCR — record manually)" do
    it "extracts full_name and contact_number when provided",
       vcr: { cassette_name: "assistant/ai/field_extractor/customer_create" } do
      result = described_class.extract_customer_fields(
        "create a new customer Juan Dela Cruz, phone +639171234567"
      )
      expect(result[:full_name]).to match(/juan/i)
      expect(result[:contact_number]).to match(/9171234567|639171234567/)
    end
  end

  describe ".extract_customer_query (VCR — record manually)" do
    it "extracts customer_code when given a code",
       vcr: { cassette_name: "assistant/ai/field_extractor/customer_query_code" } do
      result = described_class.extract_customer_query("find customer C-ABC123")
      expect(result[:customer_code]).to match(/C-?ABC123/i)
    end

    it "extracts customer_name when given a name",
       vcr: { cassette_name: "assistant/ai/field_extractor/customer_query_name" } do
      result = described_class.extract_customer_query("find a customer named Juan Dela Cruz")
      expect(result[:customer_name]).to match(/juan/i)
    end
  end

  describe ".extract_customer_update_fields (VCR — record manually)" do
    it "extracts code, attribute, and value",
       vcr: { cassette_name: "assistant/ai/field_extractor/customer_update" } do
      result = described_class.extract_customer_update_fields(
        "update customer C-ABC123 phone to +639171234567"
      )
      expect(result[:customer_code]).to match(/C-?ABC123/i)
      expect(result[:attribute].to_s).to match(/phone|contact_number|msisdn/i)
      expect(result[:value]).to match(/9171234567/)
    end
  end

  describe ".extract_add_order_fields (VCR — record manually)" do
    it "extracts customer code, item, and quantity",
       vcr: { cassette_name: "assistant/ai/field_extractor/add_order" } do
      result = described_class.extract_add_order_fields(
        "add 2 hair color to Juan Dela Cruz's order C-ABC123"
      )
      expect(result[:item_name]).to match(/hair.color/i)
      expect(result[:quantity].to_i).to eq(2)
    end
  end

  describe ".extract_remove_order_fields (VCR — record manually)" do
    it "extracts customer code and item to remove",
       vcr: { cassette_name: "assistant/ai/field_extractor/remove_order" } do
      result = described_class.extract_remove_order_fields(
        "remove haircut from C-ABC123's order"
      )
      expect(result[:item_name]).to match(/haircut/i)
    end
  end

  describe ".extract_invoice_fields (VCR — record manually)" do
    it "extracts customer code",
       vcr: { cassette_name: "assistant/ai/field_extractor/issue_invoice" } do
      result = described_class.extract_invoice_fields(
        "issue invoice for C-ABC123"
      )
      expect(result[:customer_code]).to match(/C-?ABC123/i)
    end
  end

  describe ".extract_queue_fields (VCR — record manually)" do
    it "extracts customer name and provider name",
       vcr: { cassette_name: "assistant/ai/field_extractor/queue_customer" } do
      result = described_class.extract_queue_fields(
        "queue Juan Dela Cruz with John"
      )
      expect(result[:customer_name]).to match(/juan/i)
      expect(result[:provider_name]).to match(/john/i)
    end
  end

  describe ".extract_finish_fields (VCR — record manually)" do
    it "extracts customer code",
       vcr: { cassette_name: "assistant/ai/field_extractor/finish_session" } do
      result = described_class.extract_finish_fields("finish session for C-ABC123")
      expect(result[:customer_code]).to match(/C-?ABC123/i)
    end
  end
end
