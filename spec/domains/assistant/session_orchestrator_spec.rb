# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::SessionOrchestrator do
  describe "constant resolution" do
    it "is defined under Assistant::, not Assistant::AI::" do
      expect(defined?(Assistant::SessionOrchestrator)).to eq("constant")
      expect { Assistant::AI::SessionOrchestrator }.to raise_error(NameError)
    end
  end

  describe ".start_from_queue!" do
    let(:customer) { create(:customer_record, name: "John Smith") }
    let(:provider) { create(:provider_profile, name: "Alice Cruz") }
    let(:service) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let(:queued_event) do
      event = Calendar::Event.new(
        customer: customer,
        owner: provider,
        starts_at: Time.current
      )
      event.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
      event.save!(context: :queue)
      event
    end

    it "promotes the event to :in_session in place (preserves event_id)" do
      original_id = queued_event.id
      result      = described_class.start_from_queue!(
        event: queued_event,
        provider: provider,
        services: [service]
      )
      expect(result[:event].id).to eq(original_id)
      expect(result[:event].reload.status.to_s).to eq("in_session")
    end

    it "sets the provider as the event owner" do
      result = described_class.start_from_queue!(
        event: queued_event,
        provider: provider,
        services: [service]
      )
      expect(result[:event].owner).to eq(provider)
    end

    it "creates a Commerce::Order linked to the event with :in_progress status" do
      expect do
        described_class.start_from_queue!(
          event: queued_event,
          provider: provider,
          services: [service]
        )
      end.to change(Commerce::Order, :count).by(1)

      order = Commerce::Order.last
      expect(order.status.to_s).to eq("in_progress")
      expect(order.created_by).to eq(queued_event)
    end

    it "returns event, order, customer, provider keys" do
      result = described_class.start_from_queue!(
        event: queued_event,
        provider: provider,
        services: [service]
      )
      expect(result.keys).to contain_exactly(:event, :order, :customer, :provider)
    end
  end
end
