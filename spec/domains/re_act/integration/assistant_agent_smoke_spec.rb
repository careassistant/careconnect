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
      parked_update = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "Update Dana Cole's phone to +12025550199 and email to dana.cole@example.test."
      )
      expect(parked_update[:status]).to eq(:awaiting_confirmation)
      expect(parked_update[:pending_tool]).to eq("update_customer")
      expect(customer.reload.email).not_to eq("dana.cole@example.test")

      updated = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(updated[:status]).to eq(:completed)
      expect(customer.reload.msisdn).to eq("+12025550199")
      expect(customer.reload.email).to eq("dana.cole@example.test")

      # book_appointment is not confirmable — completes in one turn.
      pin_next_id!("calendar_events", 900_000_600)
      booked = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "Book Dana Cole with provider ##{alice.code} for #{monday.iso8601} at 10am."
      )
      expect(booked[:status]).to eq(:completed)

      booking = Calendar::Event.find_by!(customer:, owner: alice)
      expect(booking).to be_status_tentative

      # "bookings" wording — reads back the same booking just created.
      listed = ReAct.run(chat:, run_at: Time.current.to_f, message: "Show Dana Cole's current bookings.")
      expect(listed[:status]).to eq(:completed)
      expect(tool_observations(chat)).to include(a_string_including(booking.hashid))

      # Gated cancel — cascades from root through booking before the gate fires.
      parked_cancel = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "Cancel Dana Cole's booking with #{alice.full_name} on #{monday.iso8601}."
      )
      expect(parked_cancel[:status]).to eq(:awaiting_confirmation)
      expect(parked_cancel[:pending_tool]).to eq("cancel_booking")
      expect(booking.reload).to be_status_tentative

      cancelled = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(cancelled[:status]).to eq(:completed)
      expect(booking.reload).to be_status_cancelled

      # "session" wording — same underlying record, different word. Proves the
      # assistant (and whichever specialist it routes to) treats "session" and
      # "booking" as the same concept rather than finding nothing / a stale record.
      final = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "Show Dana Cole's cancelled session with #{alice.full_name}."
      )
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
    end
  end

  # Analytics delegation (root -> analytics, spec §7's specialist routing) over one
  # multi-turn chat: a revenue question, then a same-chat follow-up comparison.
  # AnalyticsAgent's analyze tool result is JSON (RubyLLMToolAdapter#success_halt
  # serializes the Success payload via to_json) and always carries a `groups` array
  # (Assistant::Analytics::Query#run_aggregate/#finalize) — this proves that array
  # survives the full delegation round-trip as parseable {key,value,magnitude} data,
  # the raw material a host-side chart would render, not just prose in the envelope.
  context "with a revenue report followed by a week-over-week comparison" do
    before do
      create(:commerce_order, :completed, :with_service_item, created_at: Time.current.all_week.begin + 1.day)
      create(:commerce_order, :completed, :with_service_item, created_at: Time.current)
      create(:commerce_order, :completed, :with_service_item, created_at: 1.week.ago.all_week.begin + 1.day)
      create(:commerce_order, :completed, :with_service_item, created_at: 1.week.ago.all_week.begin + 2.days)
    end

    it "answers a revenue question and a follow-up comparison with chart-testable groups data",
      vcr: {match_requests_on: %i[method uri]} do
      chat  = ReAct.spawn(ReAct::AssistantAgent, goal: "What's the revenue this week?", account:)
      first = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(first[:status]).to eq(:completed)

      first_groups = chart_groups(chat)
      expect(first_groups).not_to be_empty
      expect(first_groups).to all(include("key", "value", "magnitude"))
      expect(first_groups.map { |group| group["magnitude"] }).to all(be_a(Numeric))

      second = ReAct.run(chat:, run_at: Time.current.to_f, message: "Compare that to last week.")
      expect(second[:status]).to eq(:completed)

      all_groups = chart_groups(chat)
      expect(all_groups.size).to be > first_groups.size
    end

    # Regression coverage for a harder phrasing: "past week" has no matching
    # preset (Assistant::Analytics::Spec::PRESETS only has calendar-week
    # presets, not a rolling "the week before last_7_days"), and the natural
    # follow-up asks the model to derive an explicit comparison range itself.
    # On mistral-small-latest this used to spiral — the model invented invalid
    # placeholder date_range values (e.g. {"from":"previous_week_start",...})
    # instead of computing literal ISO dates from recorded_at, exhausting
    # max_steps and failing. mistral-large-latest resolves it in one pass with
    # correct literal {from,to} dates, which is why AnalyticsAgent is pinned to
    # it — this test guards that behavior against a future model downgrade.
    it "resolves an ambiguous 'past week' vs 'last week' comparison without a matching preset",
      vcr: {match_requests_on: %i[method uri]} do
      chat  = ReAct.spawn(ReAct::AssistantAgent, goal: "What's the revenue for the past week?", account:)
      first = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(first[:status]).to eq(:completed)

      second = ReAct.run(chat:, run_at: Time.current.to_f, message: "Compare from last week.")
      expect(second[:status]).to eq(:completed)
    end

    # Sub-chat aware (chat.tree spans root + the analytics delegation's child chat) —
    # the analyze tool call happens two levels down from the root chat, same as
    # tool_observations above for booking/session, but also parses each JSON tool
    # message and flattens every `groups` entry found (a chat may include tool calls
    # from other sub-agents too, e.g. clerk resolving a name — those simply have no
    # `groups` key and contribute nothing).
    def chart_groups(chat)
      ReAct::Message.where(assistant_chat_id: chat.tree.map(&:id), role: "tool").order(:id).flat_map do |message|
        JSON.parse(message.content)["groups"] || []
      rescue JSON::ParserError
        []
      end
    end
  end

  # Elicitation ask-vs-assume boundary when a SPECIALIST itself can't resolve a
  # name (spec §11.4, distinct from the "ambiguous routing target" test above,
  # which is about which specialist to pick — this is about which customer
  # within clerk's own domain). Three regular customers share a first name, so
  # clerk's find_customer returns all three as equally-likely matches; clerk
  # (ZERO_BUDGET elicitation) cannot ask, so it reports the ambiguity back to
  # the root — which then asks the staff member directly via ask_user before
  # ever delegating to session, per the root's own role prompt ("Ask the staff
  # member directly only if clerk itself can't resolve one... that's genuine
  # ambiguity, not a routing shortcut").
  context "with three same-first-name customers and an ambiguous walk-in queue request" do
    let!(:jamie_alvarez) { create(:customer_record, id: 900_000_900, name: "Jamie Alvarez") }
    let!(:jamie_reyes) { create(:customer_record, id: 900_000_901, name: "Jamie Reyes") }
    let!(:jamie_santos) { create(:customer_record, id: 900_000_902, name: "Jamie Santos") }

    it "asks which Jamie is meant, then queues the selected (first-created) customer",
      vcr: {match_requests_on: %i[method uri]} do
      chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "Queue Jamie for a walk-in.", account:)
      envelope = ReAct.run(chat:, run_at: Time.current.to_f)

      expect(envelope[:status]).to eq(:awaiting_input)
      expect(envelope[:options].map { |option| option[:label] }).to include(
        a_string_including("Jamie Alvarez"), a_string_including("Jamie Reyes"), a_string_including("Jamie Santos")
      )

      resumed = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "#{jamie_alvarez.full_name} (##{jamie_alvarez.code})"
      )
      expect(resumed[:status]).to eq(:completed)

      expect(Calendar::Event.status_upcoming.where(customer: jamie_alvarez)).to exist
      expect(Calendar::Event.status_upcoming.where(customer: [jamie_reyes, jamie_santos])).not_to exist
    end
  end

  # Mid-elicitation topic change: instead of answering the pending "which
  # Jamie" question, the follow-up message abandons the walk-in queue
  # request entirely and asks for something unrelated (a customer update).
  # ReAct.run always routes a message to a resumable chat as the "decision"
  # that resolves the pending ask_user call (re_act.rb#run — any reply is
  # stamped verbatim as the tool's Observation, whatever the model actually
  # asked); this proves the root doesn't get stuck trying to force that
  # reply into an answer for a question it no longer applies to, but
  # recognizes the pivot and runs the new request through its normal flow —
  # delegating to clerk, whose gated update_customer cascades up as
  # :awaiting_confirmation same as the full-lifecycle test above.
  context "with three same-first-name customers and a mid-disambiguation topic change" do
    let!(:jamie_alvarez) { create(:customer_record, id: 900_001_100, name: "Jamie Alvarez") }
    let!(:jamie_reyes) { create(:customer_record, id: 900_001_101, name: "Jamie Reyes") }
    let!(:jamie_santos) { create(:customer_record, id: 900_001_102, name: "Jamie Santos") }

    it "abandons the pending walk-in disambiguation, then confirms and applies the update instead",
      vcr: {match_requests_on: %i[method uri]} do
      chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "Queue Jamie for a walk-in.", account:)
      envelope = ReAct.run(chat:, run_at: Time.current.to_f)

      expect(envelope[:status]).to eq(:awaiting_input)

      pivoted = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "Actually, never mind the walk-in — update #{jamie_alvarez.full_name} " \
                 "(##{jamie_alvarez.code})'s last name to Alvarado instead."
      )
      expect(pivoted[:status]).to eq(:awaiting_confirmation)
      expect(pivoted[:pending_tool]).to eq("update_customer")
      expect(jamie_alvarez.reload.full_name).to eq("Jamie Alvarez")

      updated = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(updated[:status]).to eq(:completed)
      expect(jamie_alvarez.reload.full_name).to include("Alvarado")

      expect(Calendar::Event.status_upcoming.where(customer: [jamie_alvarez, jamie_reyes, jamie_santos])).not_to exist
    end
  end

  # Provider attendance (root -> clerk -> mark_provider_late), gated the same
  # way update_customer/cancel_booking are above. v3 has full end-to-end
  # coverage for this (orchestrator_flows_spec.rb "Mark provider late
  # end-to-end"); until now the ReAct tree only had unit-level proof
  # (mark_provider_late_spec.rb, clerk_agent_spec.rb wiring), never a live
  # root-delegation smoke test.
  context "with a provider marked late through root delegation" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }

    it "confirms and marks Alice late for today", vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: "Mark Alice Cruz late today.", account:)

      parked = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked[:status]).to eq(:awaiting_confirmation)
      expect(parked[:pending_tool]).to eq("mark_provider_late")
      expect(alice.reload.late_on?(Date.current)).to be(false)

      confirmed = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(confirmed[:status]).to eq(:completed)
      expect(alice.reload.late_on?(Date.current)).to be(true)
    end
  end

  # Order upsell mid-session (root -> session -> find_product then
  # add_item_to_order), gated the same way start_queued_session/finish_session
  # are. Closes the other half of the "provider attendance" gap category:
  # unit specs existed (find_product_spec.rb, add_item_to_order_spec.rb) but
  # no smoke test proved the root can drive create -> start -> upsell ->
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

  # Booking conflict fallback (root -> booking -> book_appointment reports a
  # slot_limit conflict -> list_available_slots -> propose an alternate time).
  # BookingAgent's role prompt has carried this instruction since it was
  # written, but no smoke test proved it live end-to-end — v3's closest
  # analog tests a busy-PROVIDER walk-in fallback (a different flow, today's
  # queue not a future appointment), so this is new coverage, not a port.
  context "with a booking conflict that falls back to an alternate slot" do
    let!(:carl) { create(:customer_record, id: 900_001_300, name: "Carl Booking") }
    let!(:dana) { create(:customer_record, id: 900_001_301, name: "Dana Booked") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, :fixed_code, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
      Calendar::Event.book!(customer: dana, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
    end

    it "recovers from the conflict by finding and booking an alternate open slot",
      vcr: {match_requests_on: %i[method uri]} do
      chat   = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Book #{carl.full_name} (##{carl.code}) with #{alice.full_name} (##{alice.code}) " \
              "for #{monday.iso8601} at 10am.",
        account:
      )
      booked = ReAct.run(chat:, run_at: Time.current.to_f)

      # book_appointment is not confirmable — completes in one turn. Since booking is
      # additive per BookingAgent's role prompt, on a slot_limit conflict it calls
      # list_available_slots and books a different open time directly rather than
      # stopping to ask — no need to force a second turn to get a real booking.
      expect(booked[:status]).to eq(:completed)
      event = Calendar::Event.where(customer: carl, owner: alice).sole
      expect(event.starts_at.to_date).to eq(monday)
      expect(event.starts_at.hour).not_to eq(10)
    end
  end

  # Multi-bucket status report (root -> analytics -> analyze, chained across
  # several models/filters in one turn). v3 composes this from 3 dedicated
  # report tools (count_walk_ins_today/count_new_customers_today/
  # orders_summary_today) plus list_queue; ReAct's AnalyticsAgent has to
  # compose the same answer from its single generalized analyze tool across
  # multiple calls — untested until now whether the model reliably does so
  # for a broad, multi-part request rather than just the single-metric
  # queries the existing analytics smoke tests cover.
  context "with a full status report spanning queue, walk-ins, new customers, and orders" do
    let!(:waiting_customer) { create(:customer_record, name: "Carl Queue") }
    let!(:walk_in_customer) { create(:customer_record, name: "John WalkIn") }
    let!(:new_customer_today) { create(:customer_record, name: "Fresh Today") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:queued) do
      event = Calendar::Event.new(customer: waiting_customer, owner: Organization.current, starts_at: 20.minutes.ago)
      event.queue_with_details(title: Customer.t(:appointment, name: waiting_customer.full_name))
      event.save!(context: :queue)
      event
    end
    let!(:in_session) do
      Calendar::Event.enqueue_and_start!(
        customer: walk_in_customer, provider: alice, title: Customer.t(:appointment, name: walk_in_customer.full_name)
      )
    end
    let!(:todays_order) { create(:commerce_order, :completed, :with_service_item, created_at: Time.current) }

    it "answers a full report covering waiting, walk-ins, new customers, and orders",
      vcr: {match_requests_on: %i[method uri]} do
      chat     = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Give me today's report: how many customers are waiting, how many walk-ins, " \
              "how many new customers, and today's orders.",
        account:
      )
      envelope = ReAct.run(chat:, run_at: Time.current.to_f)

      expect(envelope[:status]).to eq(:completed)
      expect(envelope[:message]).to match(/Carl|waiting|queue/i)
      expect(envelope[:message]).to match(/walk[\s-]?in|John|session/i)
      expect(envelope[:message]).to match(/Fresh|new customer/i)
      expect(envelope[:message]).to match(/order|revenue/i)
    end
  end

  # Busy-provider fallback for a walk-in session. find_provider already reports
  # currently_busy/next_free_at (root -> clerk), so root discovers the conflict
  # before ever attempting to start anything, delegates once more to session to
  # list who's actually free (session -> list_available_providers), and asks the
  # staff member to confirm the one alternative via ask_user before proceeding.
  # Distinct from the booking conflict fallback above: booking auto-books the
  # alternate slot itself (queueing/booking is additive, no confirmation needed
  # either way), while session's start_queued_session is a confirmable write —
  # the model can't silently swap providers on its own, so a second, separate
  # confirmation (this time the system's own gate) still follows once the
  # staff member picks the alternative.
  context "with a busy named provider and one available alternative for a walk-in session" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }
    let!(:priya) { create(:provider_profile, code: "P77QRS", name: "Priya Patel") }
    # Provider::Profile#code hashes full_name + birth_date, not id — an explicit
    # code: (same technique as :fixed_code/priya above) keeps it deterministic
    # across a recording vs. replay run.
    let!(:dana) { create(:provider_profile, code: "P55DNA", name: "Dana Ruiz") }
    let!(:haircut) { create(:catalog_service, code: "SVC-HAIRCUT3", name: "Haircut") }
    let!(:cashier) { create(:commerce_cashier, account:) }
    let!(:eli) { create(:customer_record, id: 900_001_600, name: "Eli Fox") }
    let!(:busy_one) { create(:customer_record, name: "Busy One") }
    let!(:busy_two) { create(:customer_record, name: "Busy Two") }

    before do
      # Pinned once, before ANY calendar_events row in this example, so the two busy
      # sessions below and Eli's own queued event all land at deterministic ids —
      # setval bypasses transaction rollback in Postgres, so re-pinning to the same
      # fixed id after other rows already consumed it (auto-incremented) would collide
      # with those rows on a later run.
      pin_next_id!("calendar_events", 900_005_000)
      Calendar::Event.enqueue_and_start!(customer: busy_one, provider: alice, title: "Haircut")
      Calendar::Event.enqueue_and_start!(customer: busy_two, provider: priya, title: "Haircut")
    end

    it "reports the conflict, confirms the free alternative, then starts the session under it",
      vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(
        ReAct::AssistantAgent, goal: "Start Eli Fox's Haircut with Alice Cruz.", account:
      )

      # Alice is named but busy — root discovers this from clerk's own provider lookup
      # (find_provider reports currently_busy/next_free_at), finds Dana is the one free
      # alternative via a session delegation, and asks before ever attempting to start
      # anything — so this first run never reaches a gated tool at all.
      conflict = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(conflict[:status]).to eq(:awaiting_input)
      expect(conflict[:message]).to match(/Dana/i)
      expect(Calendar::Event.status_in_session.where(customer: eli)).not_to exist

      parked_switch = ReAct.run(chat:, run_at: Time.current.to_f, message: "Yes, start with Dana Ruiz.")
      expect(parked_switch[:status]).to eq(:awaiting_confirmation)
      expect(parked_switch[:pending_tool]).to eq("start_queued_session")

      switched = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(switched[:status]).to eq(:completed)
      expect(Calendar::Event.status_in_session.find_by(customer: eli, owner: dana)).to be_present
      expect(Calendar::Event.status_in_session.where(customer: eli, owner: alice)).not_to exist
    end
  end

  # Same busy-provider discovery as above, but with NO free alternative at all —
  # list_available_providers returns a Failure (list_available_providers_spec.rb
  # covers that in isolation; this is the first place it's exercised end-to-end
  # through the agent tree). Per AssistantAgent's role prompt, with nothing to
  # offer instead there's nothing to confirm either: root proceeds with the
  # ORIGINAL request and provider unchanged. start_queued_session still gates
  # and still fails the busy check on approve, so the customer ends up queued
  # (status_upcoming) behind the very provider they asked for, not started.
  context "with every provider busy and no available alternative for a walk-in session" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }
    let!(:priya) { create(:provider_profile, code: "P77QRS", name: "Priya Patel") }
    let!(:dana) { create(:provider_profile, code: "P55DNA", name: "Dana Ruiz") }
    let!(:haircut) { create(:catalog_service, code: "SVC-HAIRCUT4", name: "Haircut") }
    let!(:cashier) { create(:commerce_cashier, account:) }
    let!(:eli) { create(:customer_record, id: 900_001_700, name: "Eli Fox") }
    let!(:busy_one) { create(:customer_record, name: "Busy One") }
    let!(:busy_two) { create(:customer_record, name: "Busy Two") }
    let!(:busy_three) { create(:customer_record, name: "Busy Three") }

    before do
      pin_next_id!("calendar_events", 900_006_000)
      Calendar::Event.enqueue_and_start!(customer: busy_one, provider: alice, title: "Haircut")
      Calendar::Event.enqueue_and_start!(customer: busy_two, provider: priya, title: "Haircut")
      Calendar::Event.enqueue_and_start!(customer: busy_three, provider: dana, title: "Haircut")
    end

    it "queues the customer behind the requested provider instead of offering an alternative",
      vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(
        ReAct::AssistantAgent, goal: "Start Eli Fox's Haircut with Alice Cruz.", account:
      )

      parked = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked[:status]).to eq(:awaiting_confirmation)
      expect(parked[:pending_tool]).to eq("start_queued_session")

      finished = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(finished[:status]).to eq(:completed)
      expect(Calendar::Event.status_upcoming.find_by(customer: eli, owner: alice)).to be_present
      expect(Calendar::Event.status_in_session.where(customer: eli)).not_to exist
    end
  end

  # Reschedule through the root (root -> booking -> list_bookings then
  # reschedule_booking) — the only gated booking tool the full-lifecycle test
  # doesn't drive (it covers update/book/cancel). Codes are given in the goal
  # so the test stays about the reschedule path rather than name resolution;
  # booking still has to discover the booking_code itself via list_bookings.
  context "with an existing booking rescheduled to a new time" do
    let!(:rhea) { create(:customer_record, id: 900_002_000, name: "Rhea Cole") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, :fixed_code, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 2)
      pin_next_id!("calendar_events", 900_002_010)
      Calendar::Event.book!(customer: rhea, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
    end

    it "parks on the reschedule gate, then moves the booking on approve",
      vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Reschedule #{rhea.full_name}'s (##{rhea.code}) booking with " \
              "#{alice.full_name} (##{alice.code}) on #{monday.iso8601} to 2pm the same day.",
        account:
      )

      booking = Calendar::Event.find_by!(customer: rhea, owner: alice)
      parked  = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked[:status]).to eq(:awaiting_confirmation)
      expect(parked[:pending_tool]).to eq("reschedule_booking")
      expect(booking.reload.starts_at.hour).to eq(10)

      confirmed = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(confirmed[:status]).to eq(:completed)
      expect(booking.reload.starts_at.hour).to eq(14)
      expect(booking).to be_status_tentative
    end
  end

  # Transfer through the root (root -> clerk resolve -> session ->
  # transfer_customer). Additive like queueing — no gate, completes in one
  # turn. Names only in the goal, so it also exercises the resolution
  # prerequisite for the "transfer" action wording.
  context "with a queued customer transferred to a different provider" do
    let!(:tessa) { create(:customer_record, id: 900_002_100, name: "Tessa Brook") }
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }
    let!(:priya) { create(:provider_profile, code: "P77QRS", name: "Priya Patel") }

    before do
      pin_next_id!("calendar_events", 900_002_110)
      Calendar::Event.enqueue!(customer: tessa, provider: alice)
    end

    it "moves the queued spot from one provider to the other in one turn",
      vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Move Tessa Brook from Alice Cruz's queue to Priya Patel's.",
        account:
      )
      envelope = ReAct.run(chat:, run_at: Time.current.to_f)

      expect(envelope[:status]).to eq(:completed)
      event = Calendar::Event.status_upcoming.find_by!(customer: tessa)
      expect(event.owner).to eq(priya)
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
      event = Calendar::Event.find_by!(customer: carl)
      expect(event).to be_status_upcoming

      confirmed = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(confirmed[:status]).to eq(:completed)
      expect(event.reload).to be_status_cancelled
    end
  end

  # Provider unavailable with the reason missing from the request — drives the
  # relay contract end-to-end: clerk cannot ask (ZERO_BUDGET) and must not
  # guess a reason, so its final answer surfaces the absent/sick/emergency_leave
  # choice as a question; the root's elicitation policy names exactly this case
  # ("a specialist's final answer is itself a question") and relays it via
  # ask_user before anything is written. The staff member's answer then flows
  # back down to clerk's gated mark_provider_unavailable.
  context "with a provider unavailable and no reason given" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }

    it "relays the reason question, then confirms and marks Alice unavailable",
      vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Our provider Alice Cruz won't be coming in at all today — she didn't say why.",
        account:
      )

      asked = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(asked[:status]).to eq(:awaiting_input)
      # The three allowed reasons may arrive in the question text or as option
      # labels, depending on how the model phrases the relay — accept either.
      relayed = "#{asked[:message]} #{(asked[:options] || []).map { |option| option[:label] }.join(" ")}"
      expect(relayed).to match(/absent/i).and match(/sick/i).and match(/emergency/i)
      expect(alice.reload.unavailable_on?(Date.current)).to be(false)

      parked = ReAct.run(chat:, run_at: Time.current.to_f, message: "She's sick.")
      expect(parked[:status]).to eq(:awaiting_confirmation)
      expect(parked[:pending_tool]).to eq("mark_provider_unavailable")
      expect(alice.reload.unavailable_on?(Date.current)).to be(false)

      confirmed = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(confirmed[:status]).to eq(:completed)
      expect(alice.reload.unavailable_on?(Date.current)).to be(true)
    end
  end

  # Platform how-it-works question through the root (root -> clerk answering
  # from Assistant::PlatformKnowledge::CONTENT) — the clerk duty named in the
  # root's role that had no root-level coverage. Read-only: no gate, no writes.
  context "with a platform how-it-works question" do
    it "routes to clerk and answers from platform knowledge",
      vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "How does a walk-in customer become a regular customer?",
        account:
      )
      envelope = ReAct.run(chat:, run_at: Time.current.to_f)

      expect(envelope[:status]).to eq(:completed)
      expect(envelope[:message]).to match(/phone|email|contact/i)
      expect(chat.sub_chats.sole.agent).to eq("ReAct::ClerkAgent")
    end
  end
end
