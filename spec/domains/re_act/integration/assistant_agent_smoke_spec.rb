# frozen_string_literal: true

require "rails_helper"

# Routing basics: live two-level delegation smoke tests (spec §7, §11.4's
# ask-vs-assume eval pattern) — root on deepseek-v4-pro, leaves on
# mistral-small-latest.
#
# Part of the "ReAct AssistantAgent smoke" family (see the sibling
# assistant_agent_*_smoke_spec.rb files) — every file in the family reuses
# the SAME top-level describe string so cassette paths
# (spec/cassettes/re_act_assistant_agent_smoke/...) stayed stable when the
# original single file was split by theme. Recording and replay both run
# under the frozen ReActSmoke::RECORDED_AT clock (spec/support/re_act_smoke.rb).
# Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/assistant_agent_smoke_spec.rb
RSpec.describe "ReAct AssistantAgent smoke", :mistral, :vcr do
  include_context "ReAct smoke clock"

  let(:account) { create(:account) }

  # match_requests_on drops body matching: clerk's lookup runs through the
  # query tool, whose CSV observation embeds created_at/recorded_at with
  # second precision — the smoke clock ticks (deliberately, see
  # re_act_smoke.rb), so those seconds jitter between recording and replay.
  it "delegates an unambiguous customer lookup to the clerk sub-agent and completes",
    vcr: {match_requests_on: %i[method uri]} do
    # Customer::Record#code is derived from the row's raw id (HashID concern), and Postgres
    # sequences advance across process runs even under DatabaseCleaner's transaction
    # strategy — so an auto-assigned id would embed a different code into the LLM prompt
    # on every run, breaking cassette replay. Pin id: (distinct from booking_agent_smoke_spec's
    # 900_000_001 and clerk_agent_cascade_spec's 900_000_002). email/msisdn are also pinned:
    # the factory's Faker defaults aren't deterministic across process runs, and the lookup's
    # result (which embeds them) becomes part of a later LLM request body — an unpinned value
    # would leak nondeterminism into the recorded conversation.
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
    expect(envelope[:message]).to match(/Portia|Mendez/i)
    child = chat.sub_chats.sole
    expect(child.agent).to eq("ReAct::ClerkAgent")
  end

  # A booking ACTION naming the provider by NAME: the ROOT resolves the name
  # with its own query and delegates straight to booking with codes — no
  # clerk round-trip (design 2026-07-11-root-query-resolution).
  # method+uri: the root's query CSV embeds live second-precision timestamps
  # under the ticking smoke clock, so bodies can never match.
  it "delegates a booking naming the provider by name straight to booking — no clerk round-trip",
    vcr: {match_requests_on: %i[method uri]} do
    customer = create(:customer_record, id: 900_000_004, name: "Rhea Cole")
    alice    = create(:provider_profile, :without_default_working_hours, :fixed_code, name: "Alice Cruz")
    monday   = Date.current.next_occurring(:monday)
    create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 2)
    pin_next_id!("calendar_events", 900_000_014)

    chat     = ReAct.spawn(
      ReAct::AssistantAgent,
      goal: "Book #{customer.full_name} (##{customer.code}) with Alice Cruz on #{monday.iso8601} at 10am.",
      account:
    )
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(chat.sub_chats.map(&:agent)).to eq(["ReAct::BookingAgent"])
    booking = Calendar::Event.find_by!(customer_id: customer.id, owner: alice)
    expect(booking.starts_at.hour).to eq(10)
  end

  # Resolution no-match on an ACTION: the root's own query finds no such
  # customer, so it delegates ONCE to clerk to create, reads back the new
  # code, then delegates the queue — creation stays clerk's, resolution the
  # root's. Ids pinned: the created customer's code and the queued event's
  # session code both embed into the recorded conversation.
  it "creates a brand-new customer via clerk once, then queues them",
    vcr: {match_requests_on: %i[method uri]} do
    pin_next_id!("customer_records", 900_000_005)
    pin_next_id!("calendar_events", 900_000_024)
    chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "Queue Zara Quill for a walk-in.", account:)
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(chat.sub_chats.map(&:agent)).to eq(["ReAct::ClerkAgent", "ReAct::SessionAgent"])
    zara = Customer::Record.find_by!(first_name: "Zara")
    expect(Calendar::Event.status_upcoming.where(customer: zara)).to exist
  end

  # The restraint boundary: the root's own customers view carries no
  # phone/email, so a contact-detail question is structurally unanswerable
  # at the root and must route to clerk (whose full-column view has it).
  it "routes a contact-detail question to clerk instead of answering from its own rows",
    vcr: {match_requests_on: %i[method uri]} do
    create(
      :customer_record,
      id: 900_000_006,
      name: "Rex Palmer",
      email: "rex.palmer@example.test",
      msisdn: "+12025550166"
    )
    chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "What's Rex Palmer's phone number?", account:)
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(chat.sub_chats.sole.agent).to eq("ReAct::ClerkAgent")
    expect(envelope[:message]).to match(/555.?0166/)
  end

  # method+uri so the recording survives root-prompt wording changes. This
  # was the flakiest example on mistral (0/9 live on 2026-07-11, vs 3/3 on
  # deepseek-v4-pro — the mistral family answers vague goals with a text
  # question instead of the ask_user tool, which is part of why the root
  # model was switched).
  it "asks a clarifying question when the routing target is ambiguous",
    vcr: {match_requests_on: %i[method uri]} do
    chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "I need something done for a customer, not sure what.", account:)
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:awaiting_input)
    expect(envelope[:message]).to include("?")
    # The question must come BEFORE any delegation — a run that burns a
    # specialist round-trip and then asks would pass on status alone.
    expect(chat.sub_chats).to be_empty
  end

  # Out-of-scope guard: the role tells the assistant a request that fits none
  # of the four specialists is refused directly — no delegation, no question.
  it "declines an out-of-scope request without delegating to any specialist" do
    chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "What's the weather like today?", account:)
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(envelope[:message]).to be_present
    expect(chat.sub_chats).to be_empty
  end

  # Platform how-it-works question through the root (root -> clerk answering
  # from Assistant::PlatformKnowledge::CONTENT) — the clerk duty named in the
  # root's role that had no root-level coverage. Read-only: no gate, no writes.
  context "with a platform how-it-works question" do
    it "routes to clerk and answers from platform knowledge" do
      chat     = ReAct.spawn(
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
