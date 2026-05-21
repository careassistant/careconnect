# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::StartQueuedSession do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
  end

  describe "#execute" do
    let!(:customer) { create(:customer_record, name: "John Smith") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:bob) { create(:provider_profile, name: "Bob Tan") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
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
        event_id: queued_event.id,
        provider_id: alice.id,
        service_codes: ["HAIRCUT"]
      )
      expect(queued_event.reload.status.to_s).to eq("in_session")
    end

    it "preserves the event id (in-place update)" do
      original_id = queued_event.id
      result      = described_class.new.execute(
        event_id: queued_event.id,
        provider_id: alice.id,
        service_codes: ["HAIRCUT"]
      )
      expect(result[:event_id]).to eq(original_id)
    end

    it "returns event_code, order_code, summary" do
      result = described_class.new.execute(
        event_id: queued_event.id,
        provider_id: alice.id,
        service_codes: ["HAIRCUT"]
      )
      expect(result[:event_code]).to be_present
      expect(result[:order_code]).to be_present
      expect(result[:summary]).to match(/Session.*started/i)
    end

    it "returns not_queued when event is already in_session" do
      queued_event.update!(status: :in_session, owner: bob)
      result = described_class.new.execute(
        event_id: queued_event.id,
        provider_id: alice.id,
        service_codes: ["HAIRCUT"]
      )
      expect(result).to include(error: "not_queued", current_status: "in_session")
    end

    it "returns not_found when event_id is invalid" do
      result = described_class.new.execute(
        event_id: 0,
        provider_id: alice.id,
        service_codes: ["HAIRCUT"]
      )
      expect(result).to include(error: "not_found")
    end

    it "returns provider_not_found when provider_id is invalid" do
      result = described_class.new.execute(
        event_id: queued_event.id,
        provider_id: 0,
        service_codes: ["HAIRCUT"]
      )
      expect(result).to include(error: "provider_not_found")
    end

    it "returns service_unavailable for an unknown service code" do
      result = described_class.new.execute(
        event_id: queued_event.id,
        provider_id: alice.id,
        service_codes: ["NOSUCH"]
      )
      expect(result).to include(error: "service_unavailable")
      expect(result[:codes]).to include("NOSUCH")
    end

    it "returns provider_busy when provider has another in_session event" do
      other_customer = create(:customer_record, name: "Maria Other")
      Calendar::Event.enqueue_and_start!(
        customer: other_customer,
        provider: alice,
        title: Customer.t(:appointment, name: other_customer.full_name)
      )
      result         = described_class.new.execute(
        event_id: queued_event.id,
        provider_id: alice.id,
        service_codes: ["HAIRCUT"]
      )
      expect(result).to include(error: "provider_busy")
    end
  end
end
