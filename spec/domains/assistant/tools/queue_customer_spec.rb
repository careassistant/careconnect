# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::QueueCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class < RubyLLM::Tool).to be true }
    it { expect(described_class.trusted?).to be true }
  end

  describe "#execute" do
    let!(:carl) { create(:customer_record, name: "Carl Queue") }

    it "creates an upcoming Calendar::Event for the customer" do
      expect do
        described_class.new.execute(customer_code: carl.code)
      end.to change(Calendar::Event, :count).by(1)

      created = Calendar::Event.order(:created_at).last
      expect(created.customer).to eq(carl)
      expect(created.status.to_s).to eq("upcoming")
    end

    it "returns session_code, customer_code, queue_position, summary" do
      result = described_class.new.execute(customer_code: carl.code)
      expect(result[:session_code]).to be_present
      expect(result[:customer_code]).to eq(carl.code)
      expect(result[:queue_position]).to be_a(Integer)
      expect(result[:queue_position]).to be >= 1
      expect(result[:summary]).to match(/Carl Queue/)
    end

    it "returns already_queued with session_code when the customer is already in queue" do
      described_class.new.execute(customer_code: carl.code)
      result = described_class.new.execute(customer_code: carl.code)
      expect(result).to include(error: "already_queued")
      expect(result[:session_code]).to be_present
      expect(result[:queue_position]).to be_a(Integer)
    end

    it "returns not_found for unknown customer_code" do
      result = described_class.new.execute(customer_code: "CZZZZZ")
      expect(result).to include(error: "not_found")
    end

    context "with provider_code" do
      let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

      it "queues the customer with the provider as owner" do
        described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
        expect(Calendar::Event.order(:created_at).last.owner).to eq(alice)
      end

      it "returns the provider_code in the payload" do
        result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
        expect(result[:provider_code]).to eq(alice.code)
      end

      it "returns provider_not_found when provider_code is invalid" do
        result = described_class.new.execute(customer_code: carl.code, provider_code: "PZZZZZ")
        expect(result).to include(error: "provider_not_found")
      end

      it "blocks duplicate queueing under the SAME provider" do
        described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
        result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
        expect(result).to include(error: "already_queued")
      end

      it "rejects queueing under a provider who is unavailable today" do
        customer = create(:customer_record, name: "Cust One")
        provider = create(:provider_profile, name: "Sick Pro")
        Calendar::Schedule.mark_unavailable!(provider: provider, reason: :absent, date: Date.current)

        result = described_class.new.execute(customer_code: customer.code, provider_code: provider.code)
        expect(result[:error]).to eq("provider_unavailable")
      end

      context "queue_position scoping" do
        let!(:bob) { create(:provider_profile, name: "Bob Reyes") }
        let!(:dee) { create(:customer_record, name: "Dee Other") }
        let!(:eli) { create(:customer_record, name: "Eli Other") }

        it "reports position 1 for the first customer in a provider's line, " \
           "independent of unrelated upcoming events" do
          described_class.new.execute(customer_code: dee.code, provider_code: bob.code)
          described_class.new.execute(customer_code: eli.code) # generic line

          result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
          expect(result[:queue_position]).to eq(1)
        end

        it "increments position within the SAME provider's line" do
          described_class.new.execute(customer_code: dee.code, provider_code: alice.code)
          result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
          expect(result[:queue_position]).to eq(2)
        end
      end
    end

    context "error contracts" do
      let!(:carl) { create(:customer_record, name: "Carl Queue") }

      it "returns a structured scheduling_conflict for working-hours overlap errors" do
        allow_any_instance_of(Calendar::Event).to receive(:save!).and_raise(
          WorkingHours::InvalidConfiguration.new(:overlap, data: {start: "09:00", finish: "17:00"})
        )

        result = described_class.new.execute(customer_code: carl.code)

        expect(result[:error]).to eq(:scheduling_conflict)
        expect(result[:message]).to include("overlaps previous range")
      end

      it "returns a structured invalid key for validation failures" do
        allow_any_instance_of(Calendar::Event).to receive(:save!)
          .and_raise(ActiveRecord::RecordInvalid.new(Calendar::Event.new))

        result = described_class.new.execute(customer_code: carl.code)

        expect(result[:error]).to eq(:invalid)
        expect(result[:message]).to be_present
      end
    end
  end
end
