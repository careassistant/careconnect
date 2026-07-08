# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ReActAssistantChatJob do
  let(:account) { create(:account) }

  before { allow(ReAct).to receive(:run).and_return({status: :completed}) }

  it "spawns a fresh AssistantAgent chat carrying the message as goal when none exists" do
    described_class.new.perform(account.id, {"message" => "queue Carl for a haircut"})

    chat = ReAct::Chat.sole
    expect(chat.agent).to eq("ReAct::AssistantAgent")
    expect(chat.goal).to eq("queue Carl for a haircut")
    expect(chat.account).to eq(account)
    # The goal already carries the first turn — no separate message.
    expect(ReAct).to have_received(:run).with(chat:, run_at: kind_of(Time), message: nil)
  end

  it "resumes the account's engaged chat, passing the message as the next turn" do
    chat = ReAct.spawn(ReAct::AssistantAgent, goal: "queue Carl", account:)
    chat.messages.create!(role: "assistant", content: "Queued.", created_at: 5.minutes.ago)

    described_class.new.perform(account.id, {"message" => "now finish his session"})

    expect(ReAct::Chat.sole).to eq(chat)
    expect(ReAct).to have_received(:run)
      .with(chat:, run_at: kind_of(Time), message: "now finish his session")
  end

  it "closes an idle chat and spawns a fresh one" do
    stale = ReAct.spawn(ReAct::AssistantAgent, goal: "old business", account:)
    stale.messages.create!(role: "assistant", content: "Done.", created_at: 7.hours.ago)

    described_class.new.perform(account.id, {"message" => "new business"})

    expect(stale.reload.status).to eq("closed")
    fresh = ReAct::Chat.where.not(id: stale.id).sole
    expect(fresh.goal).to eq("new business")
    expect(ReAct).to have_received(:run).with(chat: fresh, run_at: kind_of(Time), message: nil)
  end

  it "treats a chat with no messages as active based on its own age" do
    young = ReAct.spawn(ReAct::AssistantAgent, goal: "just spawned", account:)

    described_class.new.perform(account.id, {"message" => "hello?"})

    expect(ReAct::Chat.sole).to eq(young)
    expect(young.reload.status).not_to eq("closed")
  end

  it "accepts a plain String payload" do
    described_class.new.perform(account.id, "walk-in for Ana")

    expect(ReAct::Chat.sole.goal).to eq("walk-in for Ana")
  end
end
