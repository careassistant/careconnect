# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FindCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    describe "payload structure" do
      let!(:customer) { create(:customer_record, name: "Portia Mendez") }

      it "returns id, code, full_name, phone, and email for each match" do
        result = described_class.new.execute(query: "Portia")
        expect(result[:matches].first).to include(
          id: customer.id,
          code: customer.code,
          full_name: "Portia Mendez",
          phone: customer.msisdn,
          email: customer.email
        )
      end
    end

    describe "scope: identified or anonymous today" do
      context "when customer is identified (has email)" do
        let!(:customer) { create(:customer_record, name: "Vordak Identified", msisdn: nil) }

        it "includes the customer" do
          result = described_class.new.execute(query: "Vordak")
          expect(result[:matches].map { |m| m[:id] }).to include(customer.id)
        end
      end

      context "when customer is identified (has phone)" do
        let!(:customer) { create(:customer_record, name: "Vordak Identified", email: nil) }

        it "includes the customer" do
          result = described_class.new.execute(query: "Vordak")
          expect(result[:matches].map { |m| m[:id] }).to include(customer.id)
        end
      end

      context "when customer is a walk-in created today (no email or phone)" do
        let!(:walkin) { create(:customer_record, name: "Vordak Walkin", email: nil, msisdn: nil) }

        it "includes the anonymous walk-in" do
          result = described_class.new.execute(query: "Vordak")
          expect(result[:matches].map { |m| m[:id] }).to include(walkin.id)
        end
      end

      context "when customer has no contact info and was created yesterday" do
        let!(:old_anonymous) do
          travel_to(1.day.ago) { create(:customer_record, name: "Vordak Excluded", email: nil, msisdn: nil) }
        end

        it "excludes the customer" do
          result = described_class.new.execute(query: "Vordak")
          ids = result.fetch(:matches, []).map { |m| m[:id] }
          expect(ids).not_to include(old_anonymous.id)
        end
      end
    end

    describe "truncation" do
      before do
        %w[one two three four five seven].map { |i| create(:customer_record, name: "Kellephon Person #{i}") }
      end

      it "returns at most 5 matches" do
        result = described_class.new.execute(query: "Kellephon")
        expect(result[:matches].size).to eq(5)
      end

      it "marks truncated: true when more than 5 results are found" do
        result = described_class.new.execute(query: "Kellephon")
        expect(result[:truncated]).to be true
      end
    end

    context "when <=5 results match" do
      let!(:customer) { create(:customer_record, name: "Narbacular Singleton") }

      it "marks truncated: false" do
        result = described_class.new.execute(query: "Narbacular")
        expect(result[:truncated]).to be false
      end
    end

    context "with no matches" do
      it "returns a no_matches error with a suggestion" do
        result = described_class.new.execute(query: "nobody-xyz-zzz-999")
        expect(result).to include(error: "no_matches", suggestion: be_present)
      end
    end
  end
end
