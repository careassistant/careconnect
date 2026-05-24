# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FindActiveSession do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    let!(:john) { create(:customer_record, name: "John Smith") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "SVC-HAIRCUT", name: "Haircut") }

    context "with no active session" do
      it "returns no_active_session error" do
        result = described_class.new.execute(customer_code: john.code)
        expect(result).to include(error: "no_active_session")
      end
    end

    context "with customer in an active session" do
      let!(:session) do
        queued = Calendar::Event.new(customer: john, owner: alice, starts_at: Time.current)
        queued.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
        queued.save!(context: :queue)
        Assistant::SessionOrchestrator.start_from_queue!(
          event: queued, provider: alice, services: [haircut]
        )
      end

      it "returns session_code, provider info, started_at — no event_id" do
        result = described_class.new.execute(customer_code: john.code)
        expect(result[:session_code]).to eq(session[:event].hashid)
        expect(result[:provider_name]).to eq("Alice Cruz")
        expect(result[:provider_code]).to eq(alice.code)
        expect(result[:started_at]).to be_present
        expect(result).not_to have_key(:event_id)
      end

      it "does not return :error key on success" do
        result = described_class.new.execute(customer_code: john.code)
        expect(result).not_to have_key(:error)
      end
    end

    context "with unknown customer_code" do
      it "returns customer_not_found" do
        result = described_class.new.execute(customer_code: "CZZZZZ")
        expect(result).to include(error: "customer_not_found")
      end
    end
  end
end
