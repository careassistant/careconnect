# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::CancelQueuedCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class < RubyLLM::Tool).to be true }
    it { expect(described_class.trusted?).to be false }
  end

  describe "cashier guard" do
    it { expect(described_class.cashier_required?).to be true }

    it "returns no_cashier when Current.cashier is nil" do
      Current.cashier = nil
      result = described_class.new.call(customer_code: "C-XXX")
      expect(result).to eq({error: :no_cashier})
    ensure
      Current.reset
    end
  end

  describe "#execute" do
    let!(:carl) { create(:customer_record, name: "Carl Queue") }

    context "when the customer is queued" do
      before do
        Assistant::Tools::QueueCustomer.new.execute(customer_code: carl.code)
      end

      it "cancels the upcoming event" do
        expect do
          described_class.new.execute(customer_code: carl.code)
        end.to change { Calendar::Event.status_upcoming.count }.by(-1)

        event = Calendar::Event.last
        expect(event.status.to_s).to eq("cancelled")
      end

      it "returns session_code, customer_code, customer_name, and summary" do
        result = described_class.new.execute(customer_code: carl.code)
        expect(result[:session_code]).to be_present
        expect(result[:customer_code]).to eq(carl.code)
        expect(result[:customer_name]).to eq(carl.full_name)
        expect(result[:summary]).to match(/Carl Queue/)
      end

      context "with session_code" do
        let(:queued_event) { Calendar::Event.status_upcoming.where(customer: carl).first }

        it "cancels the event identified by session_code" do
          result = described_class.new.execute(
            customer_code: carl.code,
            session_code: queued_event.hashid
          )
          expect(result[:session_code]).to eq(queued_event.hashid)
          expect(queued_event.reload.status.to_s).to eq("cancelled")
        end

        it "returns not_queued when session_code belongs to a different customer" do
          other = create(:customer_record, name: "Other Person")
          Assistant::Tools::QueueCustomer.new.execute(customer_code: other.code)
          other_event = Calendar::Event.status_upcoming.where(customer: other).first

          result = described_class.new.execute(
            customer_code: carl.code,
            session_code: other_event.hashid
          )
          expect(result).to include(error: "not_queued")
        end
      end
    end

    it "returns not_queued when the customer has no upcoming event" do
      result = described_class.new.execute(customer_code: carl.code)
      expect(result).to include(error: "not_queued", customer_code: carl.code)
    end

    it "returns not_found for an unknown customer_code" do
      result = described_class.new.execute(customer_code: "CZZZZZ")
      expect(result).to include(error: "not_found")
    end
  end
end
