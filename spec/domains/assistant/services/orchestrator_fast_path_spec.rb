# frozen_string_literal: true

require "rails_helper"

# Fast-path short-circuit: structured commands execute their tool chain directly,
# with zero LLM round-trips. The absence of any VCR cassette here — plus the
# explicit "classifier never called" guards — is what proves the LLM bypass.
RSpec.describe Assistant::Orchestrator, "fast path" do
  let(:chat) { create(:assistant_chat) }
  let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

  after { Current.reset }

  def last_assistant_payload
    JSON.parse(chat.reload.messages.by(:assistant).last.content)
  end

  # Build a genuine in_session event with an attached order (the only state
  # finish_session can close), via the same transactional path the start flow uses.
  def start_session(customer:, provider:, service:)
    event = Calendar::Event.new(customer: customer, owner: Organization.current, starts_at: Time.current)
    event.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
    event.save!(context: :queue)
    Assistant::SessionOrchestrator.start_from_queue!(event: event, provider: provider, services: [service])
    event
  end

  describe ":start command" do
    let!(:customer) { create(:customer_record, name: "John Smith") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, name: "Haircut", code: "SVC-HAIRCUT") }
    let!(:queued_event) do
      event = Calendar::Event.new(customer: customer, owner: Organization.current, starts_at: Time.current)
      event.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
      event.save!(context: :queue)
      event
    end

    let(:message) do
      "start #{customer.name} ##{queued_event.hashid} #{haircut.name} ##{haircut.code} with #{alice.name} ##{alice.code}"
    end

    it "promotes the queued session and creates an order without invoking the classifier" do
      expect(Assistant::CategoryClassifier).not_to receive(:classify)

      expect { described_class.new(chat: chat).call(message: message) }
        .to change(Commerce::Order, :count).by(1)

      expect(queued_event.reload.status.to_s).to eq("in_session")
      expect(last_assistant_payload["status"]).to eq("done")
      expect(last_assistant_payload["message"]).to include("John Smith", "Alice Cruz", "Haircut")
    end
  end

  describe ":finish command" do
    let!(:customer) { create(:customer_record, name: "Jane Cruz") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, name: "Haircut", code: "SVC-HAIRCUT") }
    let!(:in_session_event) { start_session(customer: customer, provider: alice, service: haircut) }

    it "finishes the in-progress session without invoking the classifier" do
      expect(Assistant::CategoryClassifier).not_to receive(:classify)

      described_class.new(chat: chat).call(message: "finish the session for #{customer.name} ##{in_session_event.hashid}")

      expect(in_session_event.reload.status.to_s).to eq("occured")
      expect(last_assistant_payload["status"]).to eq("done")
    end
  end

  describe ":queue_new command (create -> queue chain)" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

    it "creates the customer and queues them under the provider, no classifier" do
      expect(Assistant::CategoryClassifier).not_to receive(:classify)

      expect { described_class.new(chat: chat).call(message: "queue customer Bob Tan for #{alice.name} ##{alice.code}") }
        .to change(Customer::Record, :count).by(1)
        .and change(Calendar::Event, :count).by(1)

      expect(Customer::Record.order(:created_at).last.full_name).to eq("Bob Tan")
      expect(last_assistant_payload["status"]).to eq("done")
    end
  end

  describe ":queue_new command with a phone" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

    it "creates the customer with the provided phone and queues them" do
      expect do
        described_class.new(chat: chat).call(
          message: "queue customer Bob Tan +639171234567 for #{alice.name} ##{alice.code}"
        )
      end.to change(Customer::Record, :count).by(1)

      expect(Customer::Record.order(:created_at).last.msisdn).to eq("+639171234567")
      expect(last_assistant_payload["status"]).to eq("done")
    end

    it "queues the existing customer (no duplicate) when the phone already belongs to someone" do
      existing = create(:customer_record, name: "Existing Person", msisdn: "+639171234567")

      expect do
        described_class.new(chat: chat).call(
          message: "queue customer Bob Tan +639171234567 for #{alice.name} ##{alice.code}"
        )
      end.to change(Calendar::Event, :count).by(1).and change(Customer::Record, :count).by(0)

      expect(Calendar::Event.order(:created_at).last.customer).to eq(existing)
      expect(last_assistant_payload["status"]).to eq("done")
    end
  end

  describe "missing cashier" do
    let!(:customer) { create(:customer_record, name: "Jane Cruz") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, name: "Haircut", code: "SVC-HAIRCUT") }
    let!(:in_session_event) { start_session(customer: customer, provider: alice, service: haircut) }

    it "surfaces a friendly failure and changes no state when no cashier is checked in" do
      Current.cashier = nil

      expect do
        described_class.new(chat: chat).call(message: "finish the session for #{customer.name} ##{in_session_event.hashid}")
      end.not_to(change { in_session_event.reload.status.to_s })

      payload = last_assistant_payload
      expect(payload["status"]).to eq("failure")
      expect(payload["message"]).to match(/cashier/i)
    end
  end

  describe "scheduling conflict" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

    it "surfaces the humanized scheduling_conflict copy" do
      allow_any_instance_of(Assistant::Tools::QueueCustomer).to receive(:call).and_return(
        {error: :scheduling_conflict, message: "Invalid range: 09:00 => 17:00 - overlaps previous range"}
      )

      described_class.new(chat: chat).call(
        message: "queue customer Bob Tan for #{alice.name} ##{alice.code}"
      )

      payload = last_assistant_payload
      expect(payload["status"]).to eq("failure")
      expect(payload["message"]).to eq("That time conflicts with the provider's schedule.")
    end
  end

  describe "non-matching message" do
    it "falls through to the normal pipeline (classifier IS called)" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:out_of_scope)

      described_class.new(chat: chat).call(message: "what's the weather like?")

      expect(Assistant::CategoryClassifier).to have_received(:classify)
    end
  end

  describe "awaiting confirmation bypass" do
    it "falls through to the LLM pipeline when a confirmation is awaiting, even for a parseable command" do
      chat.update!(ai_session: {"awaiting" => "confirmation"})
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:out_of_scope)

      described_class.new(chat: chat).call(message: "queue customer Bob Tan")

      expect(Assistant::CategoryClassifier).to have_received(:classify)
    end
  end
end
