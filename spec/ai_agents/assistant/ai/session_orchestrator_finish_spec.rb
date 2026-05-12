# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::SessionOrchestrator, ".finish!" do
  let(:customer) { create(:customer_record) }
  let(:provider) { create(:provider_profile) }
  let(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }

  let!(:result) do
    described_class.start!(customer: customer, provider: provider, services: [service])
  end

  let(:event) { result[:event] }
  let(:order) { result[:order] }

  before do
    Current.account = create(:account)
    allow(Assistant::SendOrdersTodayJob).to receive(:perform_now)
  end

  it "transitions the event to :occured with ends_at set" do
    finish_result = described_class.finish!(event: event)
    expect(finish_result[:event]).to be_status_occured
    expect(finish_result[:event].ends_at).to be_present
  end

  it "transitions the order to :checking_out via CheckoutOrderJob" do
    described_class.finish!(event: event)
    expect(order.reload.status.to_s).to eq("checking_out")
  end

  it "returns a payload with event, order, and customer" do
    finish_result = described_class.finish!(event: event)
    expect(finish_result[:event]).to eq(event.reload)
    expect(finish_result[:order]).to eq(order.reload)
    expect(finish_result[:customer]).to eq(customer)
  end
end
