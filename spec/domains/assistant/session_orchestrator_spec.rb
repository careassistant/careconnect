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

  describe ".finish!" do
    let(:customer) { create(:customer_record, name: "John Smith") }
    let(:provider) { create(:provider_profile, name: "Alice Cruz") }
    let(:service)  { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }

    let(:session) do
      queued = Calendar::Event.new(customer: customer, owner: provider, starts_at: Time.current)
      queued.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
      queued.save!(context: :queue)
      described_class.start_from_queue!(event: queued, provider: provider, services: [service])
    end

    let(:event) { session[:event] }

    it "transitions the event to :occured" do
      expect { described_class.finish!(event: event) }
        .to change { event.reload.status.to_s }.from("in_session").to("occured")
    end

    it "stamps ends_at with the current time" do
      event # materialize before time travel so starts_at precedes finish_time
      finish_time = Time.current + 1.hour
      travel_to(finish_time) do
        described_class.finish!(event: event)
        expect(event.reload.ends_at).to be_within(1.second).of(finish_time)
      end
    end

    it "transitions the linked order to :checking_out" do
      expect { described_class.finish!(event: event) }
        .to change { session[:order].reload.status.to_s }.from("in_progress").to("checking_out")
    end

    it "returns event, order, customer, provider keys" do
      result = described_class.finish!(event: event)
      expect(result.keys).to contain_exactly(:event, :order, :customer, :provider)
    end

    it "returns the same event" do
      result = described_class.finish!(event: event)
      expect(result[:event].id).to eq(event.id)
    end

    it "returns the correct customer" do
      result = described_class.finish!(event: event)
      expect(result[:customer]).to eq(customer)
    end

    it "returns the correct provider" do
      result = described_class.finish!(event: event)
      expect(result[:provider]).to eq(provider)
    end
  end
end
