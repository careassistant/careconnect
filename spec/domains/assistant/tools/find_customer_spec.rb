# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FindCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    context "with a matching name fragment" do
      let!(:john) { create(:customer_record, name: "John Smith") }

      it "returns the match with code and full_name" do
        result = described_class.new.execute(query: "John")
        expect(result[:matches]).to be_an(Array)
        expect(result[:matches].first).to include(code: john.code, full_name: "John Smith")
      end

      it "marks truncated: false when <=5 results" do
        result = described_class.new.execute(query: "John")
        expect(result[:truncated]).to be false
      end
    end

    context "with no matches" do
      it "returns the no_matches error" do
        result = described_class.new.execute(query: "nobody-by-this-name-zzz")
        expect(result).to include(error: "no_matches")
        expect(result[:suggestion]).to be_present
      end
    end
  end
end
