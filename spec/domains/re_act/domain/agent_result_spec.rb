# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::AgentResult do
  it "flattens data to the top level in to_h" do
    result = described_class.new(
      status: :completed,
      message: "done",
      data: {chat_id: 7, confidence: 0.8}
    )
    expect(result.to_h).to eq(
      status: :completed, message: "done", options: [], chat_id: 7, confidence: 0.8
    )
  end

  it "serializes options as label/value hashes" do
    option = described_class::Option.new(label: "Approve", value: "approve")
    result = described_class.new(status: :awaiting_confirmation, message: "?", options: [option])
    expect(result.to_h[:options]).to eq([{label: "Approve", value: "approve"}])
  end

  it "raises on reserved-key collisions — fail loudly, never overwrite (spec §10.2)" do
    result = described_class.new(status: :completed, message: "done", data: {"status" => "sneaky"})
    expect { result.to_h }.to raise_error(ReAct::Domain::Errors::ReservedKeyCollision)
  end

  it "rejects unknown statuses" do
    expect { described_class.new(status: :meditating, message: "om") }
      .to raise_error(Dry::Struct::Error)
  end
end
