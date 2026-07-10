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

  it "asks a clarifying question when the routing target is ambiguous" do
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
