# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::EnvelopeBuilder do
  include Dry::Monads[:result]

  subject(:builder) { described_class.new }

  def outcome_mod = ReAct::Domain::RunOutcome

  it "maps Completed to :completed with the final answer as message" do
    envelope = builder.call(
      Success(outcome_mod::Completed.new(chat_id: 7)),
      chat_id: 7,
      final_answer: "All done."
    ).to_h
    expect(envelope).to eq(status: :completed, message: "All done.", options: [], chat_id: 7)
  end

  it "maps awaiting_confirmation to Approve/Deny options with pending chat" do
    outcome  = outcome_mod::Suspended.new(chat_id: 7, reason: :awaiting_confirmation, pending_chat_id: 9)
    envelope = builder.call(Success(outcome), chat_id: 7).to_h
    expect(envelope[:status]).to eq(:awaiting_confirmation)
    expect(envelope[:options]).to eq(
      [
        {label: "Approve", value: "approve"},
        {label: "Deny", value: "deny"}
      ]
    )
    expect(envelope[:chat_id]).to eq(7)
    expect(envelope[:pending_chat_id]).to eq(9)
  end

  it "maps awaiting_input with no framework options (model-proposed arrive in Phase 4)" do
    outcome = outcome_mod::Suspended.new(chat_id: 7, reason: :awaiting_input, pending_chat_id: 7)
    expect(builder.call(Success(outcome), chat_id: 7).to_h[:options]).to eq([])
  end

  it "maps paused to Resume/Cancel options" do
    outcome  = outcome_mod::Suspended.new(chat_id: 7, reason: :paused)
    envelope = builder.call(Success(outcome), chat_id: 7).to_h
    expect(envelope[:status]).to eq(:paused)
    expect(envelope[:options]).to eq(
      [
        {label: "Resume", value: "resume"},
        {label: "Cancel", value: "cancel"}
      ]
    )
    expect(envelope).not_to have_key(:pending_chat_id)
  end

  it "maps Failure[:closed] to the :closed envelope" do
    envelope = builder.call(Failure[:closed, "chat 7 is closed"], chat_id: 7).to_h
    expect(envelope[:status]).to eq(:closed)
    expect(envelope[:chat_id]).to eq(7)
  end

  it "maps a halt to :halted" do
    envelope = builder.call(Failure[:interrupted, "halted"], chat_id: 7).to_h
    expect(envelope[:status]).to eq(:halted)
    expect(envelope).not_to have_key(:reason)
  end

  it "marks a superseded halt with reason: :superseded (spec §10.1)" do
    envelope = builder.call(Failure[:interrupted, described_class::SUPERSEDED_MESSAGE], chat_id: 7).to_h
    expect(envelope[:status]).to eq(:halted)
    expect(envelope[:reason]).to eq(:superseded)
  end

  %i[llm_error circuit_open max_steps max_depth].each do |reason|
    it "maps Failure[:#{reason}] to :failed with reason and details" do
      envelope = builder.call(Failure[reason, "boom"], chat_id: 7).to_h
      expect(envelope[:status]).to eq(:failed)
      expect(envelope[:reason]).to eq(reason)
      expect(envelope[:details]).to eq("boom")
    end
  end
end
