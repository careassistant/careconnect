# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::RunOutcome do
  it "builds Completed with the root chat id" do
    expect(described_class::Completed.new(chat_id: 7).chat_id).to eq(7)
  end

  it "builds Suspended with reason and optional pending chat" do
    suspended = described_class::Suspended.new(chat_id: 7, reason: :awaiting_input)
    expect(suspended.pending_chat_id).to be_nil

    suspended = described_class::Suspended.new(
      chat_id: 7, reason: :awaiting_confirmation, pending_chat_id: 9
    )
    expect(suspended.pending_chat_id).to eq(9)
  end

  it "rejects unknown suspension reasons" do
    expect { described_class::Suspended.new(chat_id: 7, reason: :bored) }
      .to raise_error(Dry::Struct::Error)
  end
end
