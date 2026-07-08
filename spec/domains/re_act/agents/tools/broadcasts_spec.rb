# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Broadcasts do
  let(:includer) { Class.new { include ReAct::Tools::Broadcasts } }
  let(:tool) { includer.new }

  describe "#broadcast_customer" do
    it "appends the customer to Assistant::Broadcaster.customers" do
      customer = create(:customer_record)
      tool.broadcast_customer(customer)
      expect(Assistant::Broadcaster.customers).to include(customer)
    end

    it "does not append the same customer twice" do
      customer = create(:customer_record)
      2.times { tool.broadcast_customer(customer) }
      expect(Assistant::Broadcaster.customers.count(customer)).to eq(1)
    end
  end

  describe "#broadcast_provider" do
    it "appends the provider to Assistant::Broadcaster.providers" do
      provider = create(:provider_profile)
      tool.broadcast_provider(provider)
      expect(Assistant::Broadcaster.providers).to include(provider)
    end

    it "does not append the same provider twice" do
      provider = create(:provider_profile)
      2.times { tool.broadcast_provider(provider) }
      expect(Assistant::Broadcaster.providers.count(provider)).to eq(1)
    end
  end
end
