# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Task do
  let(:account) { create(:account) }

  def task_for(chat, status: :active, label: "start Neil")
    described_class.create!(account_id: account.id, root_chat: chat, status:, label:)
  end

  def chat(goal: "t")
    ReAct.spawn(ReAct::AssistantAgent, goal:, account:)
  end

  it "belongs to its root chat and exposes the account id" do
    c = chat
    t = task_for(c)
    expect(t.root_chat).to eq(c)
    expect(t.account_id).to eq(account.id)
  end

  it "defaults to active and transitions through the statuses" do
    t = task_for(chat)
    expect(t).to be_active
    t.parked!
    expect(t).to be_parked
    t.done!
    expect(t).to be_done
  end

  it ".for_account scopes to one account" do
    mine  = task_for(chat)
    other = create(:account)
    described_class.create!(account_id: other.id, root_chat: chat, label: "x")
    expect(described_class.for_account(account)).to contain_exactly(mine)
  end

  it ".open returns active + parked, most-recently-updated first, excluding done/cancelled" do
    old_parked = task_for(chat, status: :parked, label: "old")
    old_parked.update!(updated_at: 1.hour.ago)
    fresh      = task_for(chat, status: :active, label: "fresh")
    task_for(chat, status: :done, label: "gone")
    expect(described_class.for_account(account).open.to_a).to eq([fresh, old_parked])
  end
end
