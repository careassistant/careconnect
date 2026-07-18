# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Broadcasts do
  let(:includer) { Class.new { include ReAct::Tools::Broadcasts } }
  let(:tool) { includer.new }

  describe "#broadcast_customer" do
    it "appends the customer to ReAct::Broadcaster.customers" do
      customer = create(:customer_record)
      tool.broadcast_customer(customer)
      expect(ReAct::Broadcaster.customers).to include(customer)
    end

    it "does not append the same customer twice" do
      customer = create(:customer_record)
      2.times { tool.broadcast_customer(customer) }
      expect(ReAct::Broadcaster.customers.count(customer)).to eq(1)
    end
  end

  describe "#broadcast_provider" do
    it "appends the provider to ReAct::Broadcaster.providers" do
      provider = create(:provider_profile)
      tool.broadcast_provider(provider)
      expect(ReAct::Broadcaster.providers).to include(provider)
    end

    it "does not append the same provider twice" do
      provider = create(:provider_profile)
      2.times { tool.broadcast_provider(provider) }
      expect(ReAct::Broadcaster.providers.count(provider)).to eq(1)
    end
  end

  describe "#broadcast_booking" do
    it "appends the event to ReAct::Broadcaster.bookings" do
      event = Calendar::Event.book!(
        customer: create(:customer_record),
        provider: create(:provider_profile),
        starts_at: Date.current.next_occurring(:monday).in_time_zone.change(hour: 10)
      )
      tool.broadcast_booking(event)
      expect(ReAct::Broadcaster.bookings).to include(event)
    end

    it "does not append the same booking twice" do
      event = Calendar::Event.book!(
        customer: create(:customer_record),
        provider: create(:provider_profile),
        starts_at: Date.current.next_occurring(:monday).in_time_zone.change(hour: 10)
      )
      2.times { tool.broadcast_booking(event) }
      expect(ReAct::Broadcaster.bookings.count(event)).to eq(1)
    end
  end
end
