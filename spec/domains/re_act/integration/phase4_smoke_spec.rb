# frozen_string_literal: true

require "rails_helper"

# Live two-level delegation (spec §12 asserts 7–8) against
# mistral-small-latest; recorded once, replayed offline. Re-record with:
#   RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/phase4_smoke_spec.rb
# If the small model won't delegate reliably, tighten the goal wording
# first; fall back to mistral-large-latest in the demo agents only as a
# last resort (then re-record Phase 3's cassettes too).
RSpec.describe "ReAct Phase 4 smoke", :mistral, :vcr do
  let(:account) { create(:account) }

  before { ReActDemo::ArchiveTool.reset! }

  after { ReAct::Infrastructure::Signals::RedisFenceSignal.clear!(@chat_id) if @chat_id }

  it "cascades, approves with frozen args, and unwinds (assert 7)" do
    chat     = ReAct.spawn(
      ReActDemo::OrchestratorAgent,
      goal: "Use your demo tool to archive the city record for Berlin.",
      account:
    )
    @chat_id = chat.id

    parked = ReAct.run(chat:, run_at: Time.current.to_f)

    child = chat.sub_chats.sole
    expect(parked[:status]).to eq(:awaiting_confirmation)
    expect(parked[:chain]).to eq(%w[demo_orchestrator demo])
    expect(parked[:pending_tool]).to eq("archive_city")
    expect(chat.reload.status).to eq("blocked")
    expect(child.status).to eq("awaiting_confirmation")
    expect(ReActDemo::ArchiveTool.invocations).to be_empty

    envelope = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")

    expect(ReActDemo::ArchiveTool.invocations.size).to eq(1)
    expect(envelope[:status]).to eq(:completed)
    expect(chat.reload.status).to eq("completed")
    expect(child.reload.status).to eq("active") # AgentTool#call: reusable, not terminal
  end

  it "denies at depth 2 — the deepest chat replans and the tree completes (assert 8)" do
    chat     = ReAct.spawn(
      ReActDemo::OrchestratorAgent,
      goal: "Use your demo tool to archive the city record for Paris.",
      account:
    )
    @chat_id = chat.id
    ReAct.run(chat:, run_at: Time.current.to_f)

    envelope = ReAct.run(chat:, run_at: Time.current.to_f, message: "deny")

    expect(ReActDemo::ArchiveTool.invocations).to be_empty
    expect(envelope[:status]).to eq(:completed)
    child = chat.sub_chats.sole
    expect(child.reload.status).to eq("active") # AgentTool#call: reusable, not terminal
    expect(
      child.messages.where(role: "tool").where.not(tool_success: nil)
            .order(:id).first.content
    ).to include("User denied")
  end
end
