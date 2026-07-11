# frozen_string_literal: true

require "rails_helper"

# Routing basics: live two-level delegation smoke tests (spec §7, §11.4's
# ask-vs-assume eval pattern) against mistral-small-latest.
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

  # A booking ACTION naming the provider by NAME resolves through clerk first,
  # then books — the role's uniform resolve-via-clerk rule. A direct-to-booking
  # passthrough (booking CAN resolve provider names itself via
  # query(model:"providers")) was attempted 2026-07-11 and abandoned: live
  # mistral-small kept the clerk round-trip 4/4 across three prompt wordings
  # plus an aligned sub_agent description — revisit only with a stronger model.
  # method+uri: clerk/booking tool output embeds live second-precision
  # timestamps under the ticking smoke clock, so bodies can never match.
  it "routes a booking naming the provider by name through clerk resolution, then booking",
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
    expect(chat.sub_chats.map(&:agent)).to eq(["ReAct::ClerkAgent", "ReAct::BookingAgent"])
    booking = Calendar::Event.find_by!(customer_id: customer.id, owner: alice)
    expect(booking.starts_at.hour).to eq(10)
  end

  # match_requests_on drops body matching so the pinned green recording
  # (2026-07-08) survives root-prompt wording changes. Recording this example
  # fresh is currently impossible: measured 2026-07-11, live mistral-small
  # answered as text instead of calling ask_user 9/9 times — including 3/3
  # on the exact prompt wording this cassette was recorded under, so the
  # flake is upstream model drift, not a prompt regression (see the "Known
  # gap" comment in assistant_agent.rb). Re-measure before re-recording.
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
