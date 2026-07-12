# frozen_string_literal: true

require "rails_helper"

# Walk-in queue and session flows through the root: create-and-start, order
# upsell, delegation reuse vs. topic shift, transfer, and cancel-queue.
#
# Part of the "ReAct AssistantAgent smoke" family — the shared top-level
# describe string keeps cassette paths stable across the file split; both
# recording and replay run under the frozen ReActSmoke::RECORDED_AT clock
# (spec/support/re_act_smoke.rb). Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/assistant_agent_walk_in_smoke_spec.rb
RSpec.describe "ReAct AssistantAgent smoke", :mistral, :vcr do
  include_context "ReAct smoke clock"

  let(:account) { create(:account) }

  # Single-message walk-in flow (no codes at all — only names), routed to the
  # session sub-agent. Exercises AssistantAgent's implicit multi-specialist
  # chaining (spec §7's "find Bob's code, then book him with Alice" pattern):
  # the customer doesn't exist yet, so the assistant must delegate to clerk to
  # create them (and resolve the provider's code) BEFORE delegating to session
  # — session itself has no customer/provider lookup tool of its own.
  # start_queued_session/finish_session are both gated the same way
  # update_customer/cancel_booking are in the lifecycle test, one level deep
  # (root -> session).
  context "with a start -> finish walk-in session for a not-yet-existing customer" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }
    let!(:massage) { create(:catalog_service, code: "SVC-MASSAGE", name: "Massage") }
    let!(:cashier) { create(:commerce_cashier, account:) }
    let(:customer_name) { "Nora Bright" }

    it "creates the customer, starts (confirm) their session, and finishes (confirm) it",
      vcr: {match_requests_on: %i[method uri]} do
      pin_next_id!("customer_records", 900_000_700)
      pin_next_id!("calendar_events", 900_000_800)
      chat = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Start #{customer_name}'s #{massage.name} with #{alice.name}.",
        account:
      )

      parked_start = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked_start[:status]).to eq(:awaiting_confirmation)
      expect(parked_start[:pending_tool]).to eq("start_queued_session")

      customer = Customer::Record.find_by!(name: customer_name)
      event    = Calendar::Event.status_upcoming.find_by!(customer:, owner: alice)

      started = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(started[:status]).to eq(:completed)
      expect(event.reload).to be_status_in_session
      order   = Commerce::Order.find_by!(created_by: event)
      expect(order).to be_in_progress

      parked_finish = ReAct.run(chat:, run_at: Time.current.to_f, message: "Finish #{customer_name}'s session.")
      expect(parked_finish[:status]).to eq(:awaiting_confirmation)
      expect(parked_finish[:pending_tool]).to eq("finish_session")

      finished = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(finished[:status]).to eq(:completed)
      expect(event.reload).to be_status_occured
      expect(order.reload).not_to be_in_progress
      # $pry=1
      # binding.pry if $pry
    end
  end

  # Order upsell mid-session (root -> session -> find_product then
  # add_item_to_order), gated the same way start_queued_session/finish_session
  # are. Unit specs existed (find_product_spec.rb, add_item_to_order_spec.rb)
  # but no smoke test proved the root can drive create -> start -> upsell ->
  # finish as one staff conversation.
  context "with a start -> add-item -> finish walk-in session" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }
    let!(:massage) { create(:catalog_service, code: "SVC-MASSAGE", name: "Massage") }
    let!(:gel) { create(:catalog_product, code: "PRD-GEL", name: "Hair Gel") }
    let!(:cashier) { create(:commerce_cashier, account:) }
    let!(:customer) { create(:customer_record, id: 900_001_200, name: "Nora Bright") }

    it "starts the session, resolves and adds a product by name (confirm), then finishes (confirm)",
      vcr: {match_requests_on: %i[method uri]} do
      # The queued event and its order are created BY the agent mid-conversation (queue_customer /
      # start_queued_session), so there's no factory call to attach an id: to — pin the sequences
      # instead, same as the other multi-turn tests, so the recorded cassette's frozen session_code/
      # order_code tool-call args match this run's records on replay.
      pin_next_id!("calendar_events", 900_001_210)
      pin_next_id!("commerce_orders", 900_001_220)
      chat = ReAct.spawn(
        ReAct::AssistantAgent, goal: "Start Nora Bright's Massage with Alice Cruz.", account:
      )

      parked_start = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked_start[:status]).to eq(:awaiting_confirmation)
      expect(parked_start[:pending_tool]).to eq("start_queued_session")

      started = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(started[:status]).to eq(:completed)

      event = Calendar::Event.status_in_session.find_by!(customer:, owner: alice)
      order = Commerce::Order.find_by!(created_by: event)

      parked_add = ReAct.run(chat:, run_at: Time.current.to_f, message: "Add Hair Gel to Nora's order.")
      expect(parked_add[:status]).to eq(:awaiting_confirmation)
      expect(parked_add[:pending_tool]).to eq("add_item_to_order")
      expect(order.reload.line_items.find_by(catalog_item: gel)).to be_nil

      added = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(added[:status]).to eq(:completed)
      expect(order.reload.line_items.find_by(catalog_item: gel)).to be_present

      parked_finish = ReAct.run(chat:, run_at: Time.current.to_f, message: "Finish Nora's session.")
      expect(parked_finish[:status]).to eq(:awaiting_confirmation)
      expect(parked_finish[:pending_tool]).to eq("finish_session")

      finished = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(finished[:status]).to eq(:completed)
      expect(event.reload).to be_status_occured
    end
  end

  # Delegation reuse across turns (AgentTool#find_or_spawn — see
  # ARCHITECTURE.md "Delegation reuse across turns"): a session specialist
  # sub-chat left :active after completing Nora's session is a reuse
  # candidate for the NEXT delegation to session — but starting a second,
  # unrelated customer's session is a genuine topic shift
  # (Assistant::DiscourseContinuity, no LLM call), so the previous sub-chat
  # must be closed and a fresh one spawned instead of carrying Nora's
  # session context into Bob's request.
  context "with a start session for one customer followed by a different customer's session" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }
    # Provider::Profile#code hashes full_name + birth_date, not id (unlike
    # Customer::Record) — pinning id: alone leaves the factory's default
    # birth_date, and therefore the code, non-deterministic across a
    # recording vs. replay run. An explicit code: (same technique as
    # :fixed_code, just a different value so it doesn't collide with
    # Alice's) sidesteps that entirely.
    let!(:priya) { create(:provider_profile, code: "P77QRS", name: "Priya Patel") }
    let!(:massage) { create(:catalog_service, code: "SVC-MASSAGE", name: "Massage") }
    let!(:haircut) { create(:catalog_service, code: "SVC-HAIRCUT", name: "Haircut") }
    let!(:cashier) { create(:commerce_cashier, account:) }
    let!(:nora) { create(:customer_record, id: 900_001_400, name: "Nora Bright") }
    let!(:bob) { create(:customer_record, id: 900_001_410, name: "Bob Walker") }

    it "closes the reused session sub-chat when the topic shifts to a different customer's session",
      vcr: {match_requests_on: %i[method uri]} do
      pin_next_id!("calendar_events", 900_001_420)
      pin_next_id!("commerce_orders", 900_001_430)
      chat = ReAct.spawn(
        ReAct::AssistantAgent, goal: "Start Nora Bright's Massage with Alice Cruz.", account:
      )

      parked_start = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked_start[:status]).to eq(:awaiting_confirmation)
      expect(parked_start[:pending_tool]).to eq("start_queued_session")

      started = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(started[:status]).to eq(:completed)

      session_child = chat.sub_chats.find_by!(agent: "ReAct::SessionAgent")
      expect(session_child.status).to eq("active")

      pin_next_id!("calendar_events", 900_001_440)
      pin_next_id!("commerce_orders", 900_001_460)
      parked_second = ReAct.run(
        chat:, run_at: Time.current.to_f, message: "Start Bob Walker's Haircut with Priya Patel."
      )
      expect(parked_second[:status]).to eq(:awaiting_confirmation)
      expect(parked_second[:pending_tool]).to eq("start_queued_session")

      # Topic shift detected — the sub-chat that just finished Nora's session
      # is closed rather than reused, and a fresh one spawned for Bob's.
      expect(session_child.reload.status).to eq("closed")
      session_children  = chat.sub_chats.where(agent: "ReAct::SessionAgent")
      expect(session_children.count).to eq(2)
      new_session_child = session_children.where.not(id: session_child.id).sole
      expect(new_session_child.status).to eq("awaiting_confirmation")

      confirmed = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(confirmed[:status]).to eq(:completed)
      expect(Calendar::Event.status_in_session.find_by(customer: bob, owner: priya)).to be_present
    end
  end

  # Transfer through the root (root -> clerk resolve -> session ->
  # transfer_customer). Additive like queueing — no gate, completes in one
  # turn. Names only in the goal, so it also exercises the resolution
  # prerequisite for the "transfer" action wording. Asserting on the SAME
  # queued event row (not just "some upcoming event now belongs to Priya")
  # proves the spot was transferred rather than cancelled and re-queued.
  context "with a queued customer transferred to a different provider" do
    let!(:tessa) { create(:customer_record, id: 900_002_100, name: "Tessa Brook") }
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }
    let!(:priya) { create(:provider_profile, code: "P77QRS", name: "Priya Patel") }
    let!(:queued_event) do
      pin_next_id!("calendar_events", 900_002_110)
      Calendar::Event.enqueue!(customer: tessa, provider: alice)
    end

    it "moves the queued spot from one provider to the other in one turn",
      vcr: {match_requests_on: %i[method uri]} do
      chat     = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Move Tessa Brook from Alice Cruz's queue to Priya Patel's.",
        account:
      )
      envelope = ReAct.run(chat:, run_at: Time.current.to_f)

      expect(envelope[:status]).to eq(:completed)
      expect(queued_event.reload.owner).to eq(priya)
      expect(queued_event).to be_status_upcoming
    end
  end

  # Cancel-queue through the root (root -> clerk resolve -> session ->
  # cancel_queued_customer), gated like the other destructive session writes.
  context "with a queued customer removed from the queue" do
    let!(:carl) { create(:customer_record, id: 900_002_200, name: "Carl Waiting") }

    before do
      pin_next_id!("calendar_events", 900_002_210)
      Calendar::Event.enqueue!(customer: carl, provider: Organization.current)
    end

    it "parks on the cancel gate, then cancels the queued session on approve",
      vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: "Remove Carl Waiting from today's queue.", account:)

      parked = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked[:status]).to eq(:awaiting_confirmation)
      expect(parked[:pending_tool]).to eq("cancel_queued_customer")
      event  = Calendar::Event.find_by!(customer: carl)
      expect(event).to be_status_upcoming

      confirmed = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(confirmed[:status]).to eq(:completed)
      expect(event.reload).to be_status_cancelled
    end
  end
end
