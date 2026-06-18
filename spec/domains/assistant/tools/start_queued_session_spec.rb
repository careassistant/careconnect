# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::StartQueuedSession do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class.trusted?).to be true }
  end

  describe "cashier guard" do
    it { expect(described_class.cashier_required?).to be true }

    it "returns no_cashier when Current.cashier is nil" do
      Current.cashier = nil
      result = described_class.new.call(session_code: "QXXX", provider_code: "P1", service_codes: [])
      expect(result).to eq({error: :no_cashier})
    ensure
      Current.reset
    end
  end

  describe "#execute" do
    let!(:customer) { create(:customer_record, name: "John Smith") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:bob) { create(:provider_profile, name: "Bob Tan") }
    let!(:haircut) { create(:catalog_service, code: "SVC-HAIRCUT", name: "Haircut") }
    let!(:queued_event) do
      event = Calendar::Event.new(
        customer: customer,
        owner: Organization.current,
        starts_at: Time.current
      )
      event.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
      event.save!(context: :queue)
      event
    end

    it "promotes the queued event to :in_session" do
      described_class.new.execute(
        session_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(queued_event.reload.status.to_s).to eq("in_session")
    end

    it "returns session_code, order_code, summary" do
      result = described_class.new.execute(
        session_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result[:session_code]).to be_present
      expect(result[:order_code]).to be_present
      expect(result[:summary]).to match(/Session.*started/i)
    end

    it "does not return event_id in the payload" do
      result = described_class.new.execute(
        session_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result).not_to have_key(:event_id)
    end

    it "returns not_queued when event is already in_session" do
      queued_event.update!(status: :in_session, owner: bob)
      result = described_class.new.execute(
        session_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result).to include(error: "not_queued", current_status: "in_session")
    end

    it "returns not_found when session_code is invalid" do
      result = described_class.new.execute(
        session_code: "QINVALID",
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result).to include(error: "not_found")
    end

    it "returns provider_not_found when provider_code is invalid" do
      result = described_class.new.execute(
        session_code: queued_event.hashid,
        provider_code: "PZZZZZ",
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result).to include(error: "provider_not_found")
    end

    it "returns service_unavailable for an unknown service code" do
      result = described_class.new.execute(
        session_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-NOSUCH"]
      )
      expect(result).to include(error: "service_unavailable")
      expect(result[:codes]).to include("SVC-NOSUCH")
    end

    it "returns provider_busy when provider has another in_session event" do
      other_customer = create(:customer_record, name: "Maria Other")
      Calendar::Event.enqueue_and_start!(
        customer: other_customer,
        provider: alice,
        title: Customer.t(:appointment, name: other_customer.full_name)
      )
      result         = described_class.new.execute(
        session_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result).to include(error: "provider_busy")
    end
  end
end
