# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Agents::FinishSessionAgent do
  let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }
  let!(:provider) { create(:provider_profile) }
  let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
  let!(:result)   { Assistant::AI::SessionOrchestrator.start!(customer: customer, provider: provider, services: [service]) }
  let(:event)     { result[:event] }

  describe "#advance — :resolving → :done (happy path)" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_finish_fields)
        .and_return(customer_code: customer.code)
    end

    it "resolves the active event and returns the finish_session action" do
      event  # build
      outcome = described_class.new.advance("finish session for #{customer.code}")
      expect(outcome[:done]).to be true
      expect(outcome[:action]).to eq(:finish_session)
      expect(outcome[:params][:event]).to eq(event)
    end
  end

  describe "#advance — no active in_session event" do
    let!(:other_customer) { create(:customer_record, name: "Maria") }

    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_finish_fields)
        .and_return(customer_code: other_customer.code)
    end

    it "raises NeedsClarification" do
      expect {
        described_class.new.advance("finish session for #{other_customer.code}")
      }.to raise_error(Assistant::NeedsClarification, /no.+session|not.+in/i)
    end
  end

  describe "#advance — missing all identifiers" do
    before do
      allow(Assistant::AI::FieldExtractor).to receive(:extract_finish_fields)
        .and_return({})
    end

    it "raises NeedsClarification" do
      expect {
        described_class.new.advance("finish")
      }.to raise_error(Assistant::NeedsClarification, /which|customer|session/i)
    end
  end

  describe "#advance — ambiguous customer name" do
    let!(:juan_reyes) { create(:customer_record, name: "Juan Reyes") }

    before do
      # Start a session for juan_reyes too so both have active events
      Assistant::AI::SessionOrchestrator.start!(customer: juan_reyes, provider: provider, services: [service])

      allow(Assistant::AI::FieldExtractor).to receive(:extract_finish_fields)
        .and_return(customer_name: "Juan")
    end

    it "raises NeedsClarification listing the matches" do
      event  # ensure the original session also exists
      expect {
        described_class.new.advance("finish session for Juan")
      }.to raise_error(Assistant::NeedsClarification, /which one|multiple/i)
    end
  end

  describe "#advance_with_params" do
    it "executes the finish immediately when given a customer code" do
      event  # build via let!
      result = described_class.new.advance_with_params(customer_code: customer.code)
      expect(result[:done]).to be true
      expect(result[:action]).to eq(:finish_session)
      expect(result[:params][:event]).to eq(event)
    end

    it "raises NeedsClarification when no identifier is given" do
      expect {
        described_class.new.advance_with_params({})
      }.to raise_error(Assistant::NeedsClarification)
    end
  end
end
