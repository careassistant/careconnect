# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::ListQueue do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    context "with no queued customers" do
      it "returns empty queue and total_waiting: 0" do
        result = described_class.new.execute
        expect(result[:queue]).to eq([])
        expect(result[:total_waiting]).to eq(0)
      end

      it "includes an ISO-8601 recorded_at timestamp" do
        result = described_class.new.execute
        expect(result[:recorded_at]).to be_present
        expect { Time.iso8601(result[:recorded_at]) }.not_to raise_error
      end
    end

    context "with queued customers" do
      let(:provider) { create(:provider_profile) }
      let!(:alice) { create(:customer_record, name: "Alice Waiting") }
      let!(:bob) { create(:customer_record, name: "Bob Waiting") }

      before do
        Calendar::Event.enqueue!(customer: alice, provider: provider, starts_at: 30.minutes.ago)
        Calendar::Event.enqueue!(customer: bob, provider: provider, starts_at: 10.minutes.ago)
      end

      it "returns one entry per upcoming (queued) event" do
        result = described_class.new.execute
        expect(result[:total_waiting]).to eq(2)
        expect(result[:queue].size).to eq(2)
      end

      it "orders by starts_at ascending (longest waiter first)" do
        result = described_class.new.execute
        names  = result[:queue].map { |e| e[:customer_name] }
        expect(names).to eq(["Alice Waiting", "Bob Waiting"])
      end

      it "includes customer_code, customer_name, waiting_minutes" do
        result = described_class.new.execute
        first  = result[:queue].first
        expect(first[:customer_code]).to eq(alice.code)
        expect(first[:customer_name]).to eq("Alice Waiting")
        expect(first[:waiting_minutes]).to be >= 30
      end

      it "excludes in-session events from queue" do
        in_session = Calendar::Event.enqueue!(
          customer: create(:customer_record, name: "Charlie InSession"),
          provider: provider,
          starts_at: 5.minutes.ago
        )
        in_session.status_in_session!

        result = described_class.new.execute
        names  = result[:queue].map { |e| e[:customer_name] }
        expect(names).not_to include("Charlie InSession")
        expect(result[:total_waiting]).to eq(2)
      end
    end
  end
end
