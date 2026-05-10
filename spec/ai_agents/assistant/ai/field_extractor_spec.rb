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
end
