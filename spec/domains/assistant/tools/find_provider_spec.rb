# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FindProvider do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

    it "returns matches with id, code, full_name, currently_busy, next_free_at" do
      result = described_class.new.execute(query: "Alice")
      expect(result[:matches].first).to include(
        id: alice.id,
        code: alice.code,
        full_name: "Alice Cruz"
      )
      expect(result[:matches].first).to have_key(:currently_busy)
      expect(result[:matches].first).to have_key(:next_free_at)
    end

    it "marks currently_busy: false when provider has no in_session events" do
      result = described_class.new.execute(query: "Alice")
      expect(result[:matches].first[:currently_busy]).to be false
      expect(result[:matches].first[:next_free_at]).to be_nil
    end

    it "marks currently_busy: true when provider has an in_session event" do
      customer = create(:customer_record, name: "Bob Patient")
      Calendar::Event.enqueue_and_start!(
        customer: customer,
        provider: alice,
        title: "Walk-in"
      )

      result = described_class.new.execute(query: "Alice")
      expect(result[:matches].first[:currently_busy]).to be true
      expect(result[:matches].first[:next_free_at]).to be_present
    end

    it "returns no_matches when nothing matches" do
      result = described_class.new.execute(query: "nobody-providers-zzz")
      expect(result).to include(error: "no_matches")
    end

    context "when the query is an exact provider code" do
      it "resolves the provider directly by code" do
        result = described_class.new.execute(query: alice.code)

        expect(result[:matches].size).to eq(1)
        expect(result[:matches].first).to include(
          id: alice.id,
          code: alice.code,
          full_name: "Alice Cruz"
        )
      end

      it "skips the hybrid name search" do
        expect(Provider::Profile).not_to receive(:hybrid_search)
        described_class.new.execute(query: alice.code)
      end
    end
  end
end
