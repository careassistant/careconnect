# frozen_string_literal: true

require "rails_helper"

# Live two-level delegation smoke test (spec §7, §11.4's ask-vs-assume eval
# pattern) against mistral-small-latest. Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/assistant_agent_smoke_spec.rb
RSpec.describe "ReAct AssistantAgent smoke", :mistral, :vcr do
  let(:account) { create(:account) }

  def pin_next_id!(table, id)
    ActiveRecord::Base.connection.execute(
      "SELECT setval(pg_get_serial_sequence('#{table}', 'id'), #{id}, false)"
    )
  end

  it "delegates an unambiguous customer lookup to the clerk sub-agent and completes" do
    # Customer::Record#code is derived from the row's raw id (HashID concern), and Postgres
    # sequences advance across process runs even under DatabaseCleaner's transaction
    # strategy — so an auto-assigned id would embed a different code into the LLM prompt
    # on every run, breaking cassette replay. Pin id: (distinct from booking_agent_smoke_spec's
    # 900_000_001 and clerk_agent_cascade_spec's 900_000_002). email/msisdn are also pinned:
    # the factory's Faker defaults aren't deterministic across process runs, and find_customer's
    # result (which embeds them) becomes part of a later LLM request body — an unpinned value
    # would break replay the same way an unpinned code would.
    customer = create(
      :customer_record,
      id: 900_000_003,
      name: "Portia Mendez",
      email: "portia.mendez@example.test",
      msisdn: "+12025550183"
    )
    chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "Look up customer #{customer.code}.", account:)

    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    child = chat.sub_chats.sole
    expect(child.agent).to eq("ReAct::ClerkAgent")
  end

  it "asks a clarifying question when the routing target is ambiguous" do
    chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "I need something done for a customer, not sure what.", account:)
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:awaiting_input)
  end

  # Full lifecycle over ONE staff conversation (root AssistantAgent chat), each
  # turn appended as a new user message per the console_chat.rb "ask" convention
  # (config/console_chat.rb) rather than a fresh ReAct.spawn — this is how a real
  # multi-turn staff chat continues. Exercises both confirmable tools two levels
  # deep (update_customer via clerk, cancel_booking via booking — the gate/cascade
  # fires from a grandchild of the root, not the root itself) and the "session"
  # vs. "booking" wording the assistant's role prompt treats as synonyms.
  #
  # customer_records/calendar_events ids are pinned via setval (not a fixed
  # factory id — the customer and the booking are themselves created BY the
  # agent mid-conversation, so there's no factory call to attach an id: to).
  # Without pinning, the code/hashid the recorded cassette's later turns
  # reference (customer_code in update/book, booking_code in cancel) would
  # point at whatever id the LIVE recording run happened to get — replay would
  # then create a same-named but differently-coded record, and the cassette's
  # frozen tool-call args would 404 against it. match_requests_on drops body
  # matching for the same reason as booking_agent_smoke_spec: every turn's
  # outgoing body embeds a previous turn's id-derived code.
  context "with a full create -> update -> book -> list -> cancel -> list lifecycle" do
    let!(:alice) { create(:provider_profile, :without_default_working_hours, :fixed_code, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
    end

    it "creates, updates (confirm), books, lists, cancels (confirm), and lists again",
      vcr: {match_requests_on: %i[method uri]} do
      pin_next_id!("customer_records", 900_000_500)
      chat    = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Create a new customer named Dana Cole. Do not set a phone or email yet.",
        account:
      )
      created = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(created[:status]).to eq(:completed)

      customer = Customer::Record.find_by!(name: "Dana Cole")
      expect(customer.msisdn).to be_blank
      expect(customer.email).to be_blank

      # Gated update — cascades from root (assistant) through clerk before the
      # gate fires, so the root chat itself reports :blocked while clerk holds
      # :awaiting_confirmation; the envelope still resolves pending_tool correctly.
      chat.messages.by(:user).create!(
        content: "Update Dana Cole's phone to +12025550199 and email to dana.cole@example.test."
      )
      parked_update = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked_update[:status]).to eq(:awaiting_confirmation)
      expect(parked_update[:pending_tool]).to eq("update_customer")
      expect(customer.reload.email).not_to eq("dana.cole@example.test")

      updated = ReAct.run(chat:, run_at: Time.current.to_f, decision: "approve")
      expect(updated[:status]).to eq(:completed)
      expect(customer.reload.msisdn).to eq("+12025550199")
      expect(customer.reload.email).to eq("dana.cole@example.test")

      # book_appointment is not confirmable — completes in one turn.
      pin_next_id!("calendar_events", 900_000_600)
      chat.messages.by(:user).create!(
        content: "Book Dana Cole with provider ##{alice.code} for #{monday.iso8601} at 10am."
      )
      booked = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(booked[:status]).to eq(:completed)

      booking = Calendar::Event.find_by!(customer:, owner: alice)
      expect(booking).to be_status_tentative

      # "bookings" wording — reads back the same booking just created.
      chat.messages.by(:user).create!(content: "Show Dana Cole's current bookings.")
      listed = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(listed[:status]).to eq(:completed)
      expect(tool_observations(chat)).to include(a_string_including(booking.hashid))

      # Gated cancel — cascades from root through booking before the gate fires.
      chat.messages.by(:user).create!(
        content: "Cancel Dana Cole's booking with #{alice.full_name} on #{monday.iso8601}."
      )
      parked_cancel = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked_cancel[:status]).to eq(:awaiting_confirmation)
      expect(parked_cancel[:pending_tool]).to eq("cancel_booking")
      expect(booking.reload).to be_status_tentative

      cancelled = ReAct.run(chat:, run_at: Time.current.to_f, decision: "approve")
      expect(cancelled[:status]).to eq(:completed)
      expect(booking.reload).to be_status_cancelled

      # "session" wording — same underlying record, different word. Proves the
      # assistant (and whichever specialist it routes to) treats "session" and
      # "booking" as the same concept rather than finding nothing / a stale record.
      chat.messages.by(:user).create!(content: "Show Dana Cole's cancelled session with #{alice.full_name}.")
      final = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(final[:status]).to eq(:completed)
      expect(tool_observations(chat)).to include(a_string_including(booking.hashid).and(a_string_matching(/cancel/i)))
    end

    def tool_observations(chat)
      ReAct::Message.where(assistant_chat_id: chat.tree.map(&:id), role: "tool").order(:id).pluck(:content)
    end
  end

  # Single-message walk-in flow (no codes at all — only names), routed to the
  # session sub-agent. Exercises AssistantAgent's implicit multi-specialist
  # chaining (spec §7's "find Bob's code, then book him with Alice" pattern):
  # the customer doesn't exist yet, so the assistant must delegate to clerk to
  # create them (and resolve the provider's code) BEFORE delegating to session
  # — session itself has no customer/provider lookup tool of its own.
  # start_queued_session/finish_session are both gated the same way
  # update_customer/cancel_booking are above, one level deep (root -> session).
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

      started = ReAct.run(chat:, run_at: Time.current.to_f, decision: "approve")
      expect(started[:status]).to eq(:completed)
      expect(event.reload).to be_status_in_session
      order   = Commerce::Order.find_by!(created_by: event)
      expect(order).to be_in_progress

      chat.messages.by(:user).create!(content: "Finish #{customer_name}'s session.")
      parked_finish = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked_finish[:status]).to eq(:awaiting_confirmation)
      expect(parked_finish[:pending_tool]).to eq("finish_session")

      finished = ReAct.run(chat:, run_at: Time.current.to_f, decision: "approve")
      expect(finished[:status]).to eq(:completed)
      expect(event.reload).to be_status_occured
      expect(order.reload).not_to be_in_progress
    end
  end
end
