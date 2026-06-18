# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FinishSession do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class.trusted?).to be false }
  end

  describe "cashier guard" do
    it { expect(described_class.cashier_required?).to be true }

    it "returns no_cashier when Current.cashier is nil" do
      Current.cashier = nil
      result = described_class.new.call(session_code: "QXXX")
      expect(result).to eq({error: :no_cashier})
    ensure
      Current.reset
    end
  end

  describe "#execute" do
    let!(:customer) { create(:customer_record, name: "John Smith") }
    let!(:provider) { create(:provider_profile, name: "Alice Cruz") }
    let!(:service) { create(:catalog_service, name: "Haircut", code: "HAIRCUT") }

    let(:session) do
      queued = Calendar::Event.new(customer: customer, owner: provider, starts_at: Time.current)
      queued.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
      queued.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued, provider: provider, services: [service]
      )
    end

    it "transitions the event to :occured" do
      event = session[:event]
      described_class.new.execute(session_code: event.hashid)
      expect(event.reload.status.to_s).to eq("occured")
    end

    it "returns session_code, order_code, summary" do
      event  = session[:event]
      result = described_class.new.execute(session_code: event.hashid)
      expect(result[:session_code]).to eq(event.hashid)
      expect(result[:summary]).to match(/finished|closed/i)
    end

    it "returns not_found for unknown session_code" do
      result = described_class.new.execute(session_code: "QINVALID")
      expect(result).to include(error: "not_found")
    end

    it "returns not_in_session when event is not in_session" do
      event  = session[:event]
      event.update!(status: :upcoming)
      result = described_class.new.execute(session_code: event.hashid)
      expect(result).to include(error: "not_in_session")
      expect(result[:current_status]).to eq("upcoming")
    end
  end
end
