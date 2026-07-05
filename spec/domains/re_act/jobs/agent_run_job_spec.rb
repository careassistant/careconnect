# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::AgentRunJob do
  let(:account) { create(:account) }
  let(:chat) { ReAct.spawn(ReActDemo::DemoAgent, goal: "g", account:) }
  let(:envelope) { {status: :completed, message: "done", options: [], chat_id: chat.id} }
  let(:captured) { {} }

  before do
    # Capture call-time state INSIDE the stub — the tenant switch and
    # CurrentAttributes unwind once perform_now returns, so have_received
    # blocks (which run at verification time) would see reset state.
    allow(ReAct).to receive(:run) do |**args|
      captured[:args]                 = args
      captured[:tenant]               = Apartment::Tenant.current
      captured[:current_account]      = Current.account
      captured[:current_organization] = Current.organization
      envelope
    end
  end

  it "switches tenant, sets Current, and runs the chat with the fence token" do
    described_class.perform_now(account.id, chat_id: chat.id, run_at: 42.5)

    expect(captured[:args]).to eq(chat: chat, run_at: 42.5, decision: nil)
    expect(captured[:tenant]).to eq(account.current_tenant.tenant_name)
    expect(captured[:current_account]).to eq(account)
    expect(captured[:current_organization]).to eq(account.current_tenant)
  end

  it "forwards a decision on resume enqueues" do
    described_class.perform_now(account.id, chat_id: chat.id, run_at: 2.0, decision: "approve")
    expect(captured[:args]).to include(decision: "approve")
  end
end
