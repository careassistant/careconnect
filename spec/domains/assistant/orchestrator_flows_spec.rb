# frozen_string_literal: true

require "rails_helper"

RSpec.describe "v3 Orchestrator end-to-end flows", :mistral, :deepseek do
  let(:chat) { create(:assistant_chat) }

  describe "Walk-in session end-to-end" do
    # IDs are pinned so the recorded cassette's start_walk_in_session args
    # (which echo back the find_* tool results) match on replay.
    let!(:john) { create(:customer_record, id: 815, name: "John Smith") }
    let!(:alice) { create(:provider_profile, id: 463, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, name: "Haircut", code: "HAIRCUT") }

    it "starts a walk-in session in two turns",
      vcr: {
        cassette_name: "features/assistant/v3_walk_in",
        # Tool results echo back generated codes/IDs; match on method+uri to keep replay stable.
        match_requests_on: %i[method uri]
      } do
      Assistant::Orchestrator.call(chat: chat, message: "walk-in John with Alice for haircut")
      expect(chat.reload.assistant_messages.where(role: "assistant").last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      expect do
        Assistant::Orchestrator.call(chat: chat, message: "yes")
      end.to change(Calendar::Event, :count).by(1)
        .and change(Commerce::Order, :count).by(1)

      expect(Calendar::Event.order(:created_at).last.status.to_s).to eq("in_session")
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Walk-in with busy provider end-to-end" do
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

    it "two-turn busy fallback ends with John queued for Alice",
      vcr: {
        cassette_name: "features/assistant/v3_walk_in_busy",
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

      Assistant::Orchestrator.call(chat: chat, message: "walk-in John with Alice for haircut")

      reply_after_turn1 = chat.reload.assistant_messages.where(role: "assistant").last.content
      expect(reply_after_turn1).to include("(1)")
      expect(reply_after_turn1).to include("(3)")
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      upcoming_for_alice = -> { Calendar::Event.status_upcoming.where(owner: alice).count }
      in_session_count   = -> { Calendar::Event.status_in_session.count }
      before_in_session  = in_session_count.call

      expect do
        Assistant::Orchestrator.call(chat: chat, message: "1")
      end.to change { upcoming_for_alice.call }.by(1)

      expect(in_session_count.call).to eq(before_in_session)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Queue a customer end-to-end" do
    let!(:carl) { create(:customer_record, name: "Carl Queue") }

    it "queues Carl in the generic line after confirmation",
      vcr: {
        cassette_name: "features/assistant/v3_queue_customer",
        match_requests_on: %i[method uri]
      } do
      # See sibling specs for the find_by stub pattern — apply if cassette uses LLM-emitted IDs.
      allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:id].present? ? carl : orig.call(**args)
      end

      Assistant::Orchestrator.call(chat: chat, message: "queue Carl")
      expect(chat.reload.assistant_messages.where(role: "assistant").last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      expect do
        Assistant::Orchestrator.call(chat: chat, message: "yes")
      end.to change(Calendar::Event.status_upcoming, :count).by(1)

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Start a queued customer's session end-to-end" do
    let!(:john) { create(:customer_record, name: "John Queued") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:queued_event) do
      # Put John in the generic queue first.
      event = Calendar::Event.new(
        customer: john,
        owner: Organization.current,
        starts_at: Time.current
      )
      event.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
      event.save!(context: :queue)
      event
    end

    it "promotes the queued customer to an in-session walk-in",
      vcr: {
        cassette_name: "features/assistant/v3_start_queued_session",
        match_requests_on: %i[method uri]
      } do
      pending(
        "Promotion from queue → in_session is not supported by current tools. " \
        "Calendar::Event.verify_customer_uniqueness blocks creating an in_session " \
        "event when the customer has an upcoming event same-day. " \
        "Future work: add a `start_queued_session(event_id, provider_id)` tool that " \
        "transitions the existing event in-place."
      )

      allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:id].present? ? john : orig.call(**args)
      end
      allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:id].present? ? alice : orig.call(**args)
      end

      Assistant::Orchestrator.call(chat: chat, message: "start session for John with Alice for haircut")
      expect(chat.reload.assistant_messages.where(role: "assistant").last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      expect do
        Assistant::Orchestrator.call(chat: chat, message: "yes")
      end.to change(Calendar::Event.status_in_session, :count).by(1)

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Finish in-session customer end-to-end" do
    let!(:john) { create(:customer_record, name: "John Active") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:session) do
      Assistant::SessionOrchestrator.start!(customer: john, provider: alice, services: [haircut])
    end

    it "finishes John's session after confirmation",
      vcr: {
        cassette_name: "features/assistant/v3_finish_session",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:id].present? ? john : orig.call(**args)
      end
      allow(Calendar::Event).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:id].present? ? session[:event] : orig.call(**args)
      end

      Assistant::Orchestrator.call(chat: chat, message: "finish John's session")
      expect(chat.reload.assistant_messages.where(role: "assistant").last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      event = session[:event]
      expect do
        Assistant::Orchestrator.call(chat: chat, message: "yes")
      end.to change { event.reload.status.to_s }.from("in_session").to("occured")

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end
end
