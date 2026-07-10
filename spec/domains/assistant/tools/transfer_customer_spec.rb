# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::TransferCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class < RubyLLM::Tool).to be true }
    it { expect(described_class.trusted?).to be true }
  end

  describe "#execute" do
    let!(:carl) { create(:customer_record, name: "Carl Transfer") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:bob) { create(:provider_profile, name: "Bob Reyes") }

    before do
      Assistant::Tools::QueueCustomer.new.execute(
        customer_code: carl.code,
        provider_code: alice.code
      )
    end

    context "when transferring to a different provider" do
      it "updates the event owner to the new provider" do
        described_class.new.execute(customer_code: carl.code, provider_code: bob.code)
        event = Calendar::Event.status_upcoming.where(customer: carl).first
        expect(event.owner).to eq(bob)
      end

      it "returns a success payload with from/to provider codes" do
        result = described_class.new.execute(customer_code: carl.code, provider_code: bob.code)
        expect(result[:session_code]).to be_present
        expect(result[:customer_code]).to eq(carl.code)
        expect(result[:customer_name]).to eq(carl.full_name)
        expect(result[:from_provider_code]).to eq(alice.code)
        expect(result[:to_provider_code]).to eq(bob.code)
        expect(result[:summary]).to match(/Bob Reyes/)
      end
    end

    context "when transferring to the generic queue" do
      it "sets the event owner to Organization.current" do
        described_class.new.execute(customer_code: carl.code, provider_code: "generic")
        event = Calendar::Event.status_upcoming.where(customer: carl).first
        expect(event.owner).to eq(Organization.current)
      end

      it "returns nil for to_provider_code" do
        result = described_class.new.execute(customer_code: carl.code, provider_code: "generic")
        expect(result[:to_provider_code]).to be_nil
        expect(result[:from_provider_code]).to eq(alice.code)
      end
    end

    it "returns not_found for an unknown customer_code" do
      result = described_class.new.execute(customer_code: "CZZZZZ", provider_code: bob.code)
      expect(result).to include(error: "not_found")
    end

    it "returns not_queued when the customer has no upcoming event" do
      Calendar::Event.status_upcoming.where(customer: carl).update_all(status: :cancelled)
      result = described_class.new.execute(customer_code: carl.code, provider_code: bob.code)
      expect(result).to include(error: "not_queued")
    end

    it "returns provider_not_found for an unknown provider_code" do
      result = described_class.new.execute(customer_code: carl.code, provider_code: "PZZZZZ")
      expect(result).to include(error: "provider_not_found")
    end

    it "returns already_assigned when the customer is already under that provider" do
      result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code)
      expect(result).to include(error: "already_assigned")
    end

    it "returns already_assigned when transferring to generic and already in generic queue" do
      described_class.new.execute(customer_code: carl.code, provider_code: "generic")
      result = described_class.new.execute(customer_code: carl.code, provider_code: "generic")
      expect(result).to include(error: "already_assigned")
    end

    context "when a session_code is given" do
      it "transfers the event matching the session_code" do
        target = Calendar::Event.status_upcoming.where(customer: carl).first

        described_class.new.execute(
          customer_code: carl.code, provider_code: bob.code, session_code: target.hashid
        )

        expect(target.reload.owner).to eq(bob)
      end

      it "returns not_queued when the session_code belongs to a different customer" do
        other = create(:calendar_event, :queued_customer)

        result = described_class.new.execute(
          customer_code: carl.code, provider_code: bob.code, session_code: other.hashid
        )

        expect(result).to include(error: "not_queued")
      end
    end

    it "returns an invalid error instead of raising when the new provider's slot capacity is full" do
      bob.working_hours.update_all(slots: 1)
      Assistant::Tools::QueueCustomer.new.execute(
        customer_code: create(:customer_record).code,
        provider_code: bob.code
      )

      result = described_class.new.execute(customer_code: carl.code, provider_code: bob.code)

      expect(result).to include(error: :invalid)
      expect(Calendar::Event.status_upcoming.where(customer: carl).first.owner).to eq(alice)
    end

    it "rejects transferring to a provider who is unavailable today" do
      customer = create(:customer_record, name: "Cust Two")
      from     = create(:provider_profile, name: "From Pro")
      to       = create(:provider_profile, name: "To Pro")
      Assistant::Tools::QueueCustomer.new.execute(customer_code: customer.code, provider_code: from.code)
      Calendar::Schedule.mark_unavailable!(provider: to, reason: :sick, date: Date.current)

      result = described_class.new.execute(customer_code: customer.code, provider_code: to.code)
      expect(result[:error]).to eq("provider_unavailable")
    end
  end
end
