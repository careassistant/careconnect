# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::EnvelopeBuilder do
  include Dry::Monads[:result]

  subject(:builder) { described_class.new }

  def outcome_mod = ReAct::Domain::RunOutcome

  def suspended_outcome(reason:, pending_chat_id: nil, chat_id: 7)
    outcome_mod::Suspended.new(chat_id:, reason:, pending_chat_id:)
  end

  it "maps Completed to :completed with the final answer as message" do
    envelope = builder.call(
      Success(outcome_mod::Completed.new(chat_id: 7)),
      chat_id: 7,
      final_answer: ReAct::Domain::Steps::FinalAnswer.new(text: "All done.")
    ).to_h
    expect(envelope).to eq(status: :completed, message: "All done.", options: [], chat_id: 7)
  end

  it "splats a schema'd final answer's data alongside chat_id" do
    envelope = builder.call(
      Success(outcome_mod::Completed.new(chat_id: 7)),
      chat_id: 7,
      final_answer: ReAct::Domain::Steps::FinalAnswer.new(text: "Found it.", data: {"confidence" => 0.9})
    ).to_h
    expect(envelope).to eq(
      status: :completed, message: "Found it.", options: [], chat_id: 7, confidence: 0.9
    )
  end

  it "still raises ReservedKeyCollision when a schema field shadows a reserved key" do
    envelope = builder.call(
      Success(outcome_mod::Completed.new(chat_id: 7)),
      chat_id: 7,
      final_answer: ReAct::Domain::Steps::FinalAnswer.new(text: "x", data: {"status" => "sneaky"})
    )
    expect { envelope.to_h }.to raise_error(ReAct::Domain::Errors::ReservedKeyCollision)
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

  describe "pending enrichment (design §3.4)" do
    let(:pending_confirmation) do
      {
        chain: %w[demo_orchestrator demo],
        pending_tool: "archive_city",
        pending_args: {"city" => "Berlin"}
      }
    end

    it "enriches awaiting_confirmation with chain, pending tool and args" do
      outcome  = suspended_outcome(reason: :awaiting_confirmation, pending_chat_id: 9)
      envelope = builder.call(Success(outcome), chat_id: 1, pending: pending_confirmation).to_h

      expect(envelope[:chain]).to eq(%w[demo_orchestrator demo])
      expect(envelope[:pending_tool]).to eq("archive_city")
      expect(envelope[:pending_args]).to eq({"city" => "Berlin"})
      expect(envelope[:message]).to eq(
        %(demo_orchestrator → demo wants to run archive_city({"city":"Berlin"}))
      )
      expect(envelope[:options].map { |option| option[:value] }).to eq(%w[approve deny])
    end

    it "prefers a tool-supplied pending_message over the mechanical rendering" do
      outcome = suspended_outcome(reason: :awaiting_confirmation, pending_chat_id: 9)
      pending = pending_confirmation.merge(pending_message: "Finish Nora Bright's session — confirm?")

      envelope = builder.call(Success(outcome), chat_id: 1, pending:).to_h
      expect(envelope[:message]).to eq("Finish Nora Bright's session — confirm?")
    end

    it "enriches awaiting_input with the question and model-proposed options" do
      outcome = suspended_outcome(reason: :awaiting_input, pending_chat_id: 9)
      pending = {
        chain: %w[asker],
        pending_tool: "ask_user",
        pending_args: {"question" => "Which city?", "options" => %w[Paris Berlin]}
      }

      envelope = builder.call(Success(outcome), chat_id: 1, pending:).to_h

      expect(envelope[:question]).to eq("Which city?")
      expect(envelope[:message]).to eq("Which city?")
      expect(envelope[:chain]).to eq(%w[asker])
      expect(envelope[:options]).to eq(
        [
          {label: "Paris", value: "Paris"}, {label: "Berlin", value: "Berlin"}
        ]
      )
    end

    it "caps model-proposed awaiting_input options at MAX_INPUT_OPTIONS, keeping the first ones" do
      outcome = suspended_outcome(reason: :awaiting_input, pending_chat_id: 9)
      pending = {
        chain: %w[asker],
        pending_tool: "ask_user",
        pending_args: {
          "question" => "Which Jamie?",
          "options" => %w[Alvarez Reyes Santos Cruz Patel Ruiz]
        }
      }

      envelope = builder.call(Success(outcome), chat_id: 1, pending:).to_h

      expect(envelope[:options].map { |option| option[:label] }).to eq(%w[Alvarez Reyes Santos Cruz])
      expect(envelope[:question]).to eq("Which Jamie?")
    end

    it "keeps the Phase 3 shape when no pending context is given" do
      outcome  = suspended_outcome(reason: :awaiting_confirmation, pending_chat_id: 9)
      envelope = builder.call(Success(outcome), chat_id: 1).to_h
      expect(envelope[:message]).to eq("Awaiting confirmation")
      expect(envelope).not_to have_key(:chain)
    end
  end
end
