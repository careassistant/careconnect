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
      result          = described_class.new.call(session_code: "QXXX", provider_code: "P1", service_codes: [])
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
    let!(:massage) { create(:catalog_service, code: "SVC-MASSAGE", name: "Massage") }

    # Event owned by the org (the normal queue_customer flow)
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

    # Event already pre-assigned to a provider (queue_customer with pro assignment)
    let!(:assigned_queued_event) do
      event = Calendar::Event.new(
        customer: create(:customer_record, name: "Maria Santos"),
        owner: alice,
        starts_at: Time.current
      )
      event.queue_with_details(title: Customer.t(:appointment, name: "Maria Santos"))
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

    it "summary includes customer name, provider name, and service names" do
      result = described_class.new.execute(
        session_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result[:summary]).to include("John Smith", "Alice Cruz", "Haircut")
    end

    it "accepts multiple service codes" do
      result = described_class.new.execute(
        session_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: %w[SVC-HAIRCUT SVC-MASSAGE]
      )
      expect(result[:session_code]).to be_present
      expect(result[:summary]).to include("Haircut", "Massage")
    end

    it "does not return event_id in the payload" do
      result = described_class.new.execute(
        session_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(result).not_to have_key(:event_id)
    end

    it "registers the customer, provider, session, and order with Broadcaster" do
      Assistant::Broadcaster.reset
      described_class.new.execute(
        session_code: queued_event.hashid,
        provider_code: alice.code,
        service_codes: ["SVC-HAIRCUT"]
      )
      expect(Assistant::Broadcaster.customers).to include(customer)
      expect(Assistant::Broadcaster.providers).to include(alice)
      expect(Assistant::Broadcaster.sessions).not_to be_empty
      expect(Assistant::Broadcaster.orders).not_to be_empty
    end

    describe "provider resolution" do
      it "uses the given provider_code when present and valid" do
        described_class.new.execute(
          session_code: queued_event.hashid,
          provider_code: alice.code,
          service_codes: ["SVC-HAIRCUT"]
        )
        expect(queued_event.reload.owner).to eq(alice)
      end

      it "falls back to event.owner when provider_code is blank" do
        result = described_class.new.execute(
          session_code: assigned_queued_event.hashid,
          provider_code: nil,
          service_codes: ["SVC-HAIRCUT"]
        )
        expect(result[:session_code]).to be_present
        expect(assigned_queued_event.reload.status.to_s).to eq("in_session")
      end

      it "returns provider_not_found when provider_code is given but does not match any profile" do
        result = described_class.new.execute(
          session_code: queued_event.hashid,
          provider_code: "PZZZZZ",
          service_codes: ["SVC-HAIRCUT"]
        )
        expect(result).to include(error: "provider_not_found")
      end
    end

    describe "error cases" do
      it "returns not_found when session_code contains characters outside the hashid alphabet" do
        result = described_class.new.execute(
          session_code: "QINVALID",
          provider_code: alice.code,
          service_codes: ["SVC-HAIRCUT"]
        )
        expect(result).to include(error: "not_found")
      end

      it "returns not_found when session_code decodes to a non-existent record" do
        orphan_customer = create(:customer_record, name: "Orphan Person")
        orphan          = Calendar::Event.new(
          customer: orphan_customer,
          owner: Organization.current,
          starts_at: Time.current
        )
        orphan.queue_with_details(title: "Orphan appointment")
        orphan.save!(context: :queue)
        orphan_code     = orphan.hashid
        orphan.destroy!

        result = described_class.new.execute(
          session_code: orphan_code,
          provider_code: alice.code,
          service_codes: ["SVC-HAIRCUT"]
        )
        expect(result).to include(error: "not_found")
      end

      it "returns not_found when session_code is an array of valid codes" do
        result = described_class.new.execute(
          session_code: [queued_event.hashid, assigned_queued_event.hashid],
          provider_code: alice.code,
          service_codes: ["SVC-HAIRCUT"]
        )
        expect(result).to include(error: "not_found")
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

      it "returns not_queued with the actual current_status when event has status occured" do
        queued_event.update!(status: :occured, owner: bob)
        result = described_class.new.execute(
          session_code: queued_event.hashid,
          provider_code: alice.code,
          service_codes: ["SVC-HAIRCUT"]
        )
        expect(result).to include(error: "not_queued", current_status: "occured")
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

      it "returns service_unavailable listing only the missing codes when mixed with valid ones" do
        result = described_class.new.execute(
          session_code: queued_event.hashid,
          provider_code: alice.code,
          service_codes: %w[SVC-HAIRCUT SVC-NOSUCH]
        )
        expect(result).to include(error: "service_unavailable")
        expect(result[:codes]).to eq(["SVC-NOSUCH"])
      end

      it "returns provider_busy with current_session_code when provider has another in_session event" do
        other_customer = create(:customer_record, name: "Maria Other")
        busy_event     = Calendar::Event.enqueue_and_start!(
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
        expect(result[:current_session_code]).to eq(busy_event.hashid)
      end

      it "does not treat the event being promoted as a busy conflict for its own provider" do
        # queued_event is now the in_session event owned by alice (a different event from the one we promote)
        queued_event.update!(status: :in_session, owner: alice)
        other_queued = Calendar::Event.new(
          customer: create(:customer_record, name: "Extra Customer"),
          owner: Organization.current,
          starts_at: Time.current
        )
        other_queued.queue_with_details(title: "Appointment")
        other_queued.save!(context: :queue)

        result = described_class.new.execute(
          session_code: other_queued.hashid,
          provider_code: alice.code,
          service_codes: ["SVC-HAIRCUT"]
        )
        # alice is genuinely busy with queued_event — the exclude guard only skips
        # other_queued (the event being promoted), not queued_event
        expect(result).to include(error: "provider_busy")
        expect(result[:current_session_code]).to eq(queued_event.hashid)
      end

      context "when SessionOrchestrator raises ActiveRecord::RecordInvalid" do
        before do
          allow(Assistant::SessionOrchestrator)
            .to receive(:start_from_queue!)
            .and_raise(ActiveRecord::RecordInvalid)
        end

        it "returns an error hash containing the exception message string" do
          result = described_class.new.execute(
            session_code: queued_event.hashid,
            provider_code: alice.code,
            service_codes: ["SVC-HAIRCUT"]
          )
          expect(result).to have_key(:error)
          expect(result[:error]).to be_a(String)
        end
      end
    end
  end
end
