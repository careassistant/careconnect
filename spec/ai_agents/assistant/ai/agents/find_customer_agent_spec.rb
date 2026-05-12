# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Agents::FindCustomerAgent do
  let!(:juan)  { create(:customer_record, name: "Juan Dela Cruz") }
  let!(:maria) { create(:customer_record, name: "Maria Santos") }

  describe "#advance — single match" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_query)
        .and_return(customer_name: "Juan")
    end

    it "returns a done result with the customer info" do
      result = described_class.new.advance("find Juan")
      expect(result[:done]).to be true
      expect(result[:reply]).to include("Juan Dela Cruz", juan.code)
    end
  end

  describe "#advance — no match" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_query)
        .and_return(customer_name: "Nonexistent")
    end

    it "returns done with a 'no match' reply" do
      result = described_class.new.advance("find Nonexistent")
      expect(result[:done]).to be true
      expect(result[:reply]).to match(/no.+match|no customer/i)
    end
  end

  describe "#advance — multiple matches" do
    before do
      create(:customer_record, name: "Juan Reyes")
      allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_query)
        .and_return(customer_name: "Juan")
    end

    it "lists all matches" do
      result = described_class.new.advance("find Juan")
      expect(result[:done]).to be true
      expect(result[:reply]).to include("Juan Dela Cruz", "Juan Reyes")
    end
  end

  describe "#advance — exact code lookup" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_query)
        .and_return(customer_code: juan.code)
    end

    it "finds by code directly" do
      result = described_class.new.advance("find #{juan.code}")
      expect(result[:done]).to be true
      expect(result[:reply]).to include("Juan Dela Cruz")
    end
  end

  describe "#advance — empty query" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_customer_query)
        .and_return({})
    end

    it "raises NeedsClarification" do
      expect {
        described_class.new.advance("find")
      }.to raise_error(Assistant::NeedsClarification, /search.+by/i)
    end
  end

  describe "#advance_with_params" do
    it "executes the lookup immediately without confirmation" do
      result = described_class.new.advance_with_params(customer_name: "Juan")
      expect(result[:done]).to be true
      expect(result[:reply]).to include("Juan Dela Cruz", juan.code)
    end

    it "raises NeedsClarification with no search criteria" do
      expect {
        described_class.new.advance_with_params({})
      }.to raise_error(Assistant::NeedsClarification)
    end
  end
end
