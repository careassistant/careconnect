# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::ConfirmationTtlSweeperJob do
  let(:account) { create(:account) }

  def parked_chat(age:)
    ReAct::Chat.create!(
      account:,
      agent: "ReActDemo::DemoAgent",
      goal: "g",
      depth: 0,
      status: :awaiting_confirmation
    )
      .tap { |chat| chat.update_column(:updated_at, age.ago) }
  end

  it "enqueues an expiry resume for chats parked past their confirmation_ttl" do
    stale = parked_chat(age: 2.days)

    expect { described_class.perform_now }.to have_enqueued_job(ReAct::AgentRunJob)
      .with(account.id,
        hash_including(
          chat_id: stale.id,
          decision: ReAct::Application::ApplyDecision::EXPIRE
        ))
  end

  it "leaves freshly parked chats alone" do
    parked_chat(age: 1.hour)

    expect { described_class.perform_now }.not_to have_enqueued_job(ReAct::AgentRunJob)
  end
end
