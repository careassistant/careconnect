# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Orchestrator, :mistral, :deepseek do
  let(:chat) { create(:assistant_chat) }

  describe ".call — short-circuit: negative + pending" do
    it "broadcasts cancelled and clears pending when message is bare 'no'" do
      Assistant::SessionStore.set_pending(chat, summary: "Create John", category: "customer_ops")

      expect { described_class.call(chat: chat, message: "no") }
        .to change { chat.reload.assistant_messages.where(role: "assistant").count }.by(1)

      expect(chat.assistant_messages.where(role: "assistant").last.content).to match(/cancelled/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe ".call — short-circuit: out_of_scope (no DeepSeek call)" do
    it "broadcasts the fixed refusal text when classifier returns :out_of_scope",
      vcr: {cassette_name: "assistant/orchestrator/out_of_scope_delete"} do
      described_class.call(chat: chat, message: "delete customer John")
      expect(chat.assistant_messages.where(role: "assistant").last.content).to match(/can't help/i)
    end
  end

  describe ".call — confirm flow (full two-turn)" do
    it "asks for confirm on first turn, creates customer on second turn",
      vcr: {
        cassette_name: "assistant/orchestrator/create_customer_confirm_flow",
        # Tool results echo back generated codes/IDs; match on method+uri to keep replay stable.
        match_requests_on: %i[method uri]
      } do
      expect do
        described_class.call(chat: chat, message: "add Jane Doe with phone +639171234567")
      end.not_to change(Customer::Record, :count)

      expect(chat.assistant_messages.where(role: "assistant").last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      expect do
        described_class.call(chat: chat, message: "yes")
      end.to change(Customer::Record, :count).by(1)

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe ".call — walk-in with busy provider falls back to numbered options" do
    let!(:john) { create(:customer_record, name: "John Smith") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:other) { create(:customer_record, name: "Maria Other") }
    let!(:busy_event) do
      Calendar::Event.enqueue_and_start!(
        customer: other,
        provider: alice,
        title: Customer.t(:appointment, name: other.full_name)
      )
    end

    it "asks staff to pick when provider busy, executes pick on '1'",
      vcr: {
        cassette_name: "assistant/orchestrator/walk_in_busy_provider_pick_queue_for_provider",
        match_requests_on: %i[method uri]
      } do
      # The cassette captures the LLM emitting queue_customer with the
      # customer_id / provider_id present at recording time. On replay those
      # AR ids differ, so map any lookup back to the records this spec creates.
      allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:id].present? ? john : orig.call(**args)
      end
      allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:id].present? ? alice : orig.call(**args)
      end

      described_class.call(chat: chat, message: "walk-in John with Alice for haircut")

      reply_after_turn1 = chat.reload.assistant_messages.where(role: "assistant").last.content
      expect(reply_after_turn1).to include("(1)")
      expect(reply_after_turn1).to include("(3)")
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      upcoming_for_alice = -> { Calendar::Event.status_upcoming.where(owner: alice).count }
      in_session_count   = -> { Calendar::Event.status_in_session.count }
      before_in_session  = in_session_count.call

      expect do
        described_class.call(chat: chat, message: "1")
      end.to change { upcoming_for_alice.call }.by(1)

      expect(in_session_count.call).to eq(before_in_session)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end
end
