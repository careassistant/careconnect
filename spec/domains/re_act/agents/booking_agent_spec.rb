# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::BookingAgent do
  it "answers .config with the expected name, model, tools, elicitation, and policy" do
    config = described_class.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("booking")
    expect(config.model).to eq("mistral-small-latest")
    expect(config.tools.map(&:name)).to contain_exactly(
      "book_appointment",
      "cancel_booking",
      "reschedule_booking",
      "list_available_slots",
      "list_bookings",
      "find_provider",
      "list_available_providers"
    )
    expect(config.elicitation_prompt).to eq(ReAct::Elicitation::ZERO_BUDGET)
    expect(config.policy.max_steps).to eq(6)
  end

  it "gates cancel_booking and reschedule_booking, auto-runs the rest" do
    gated = %w[cancel_booking reschedule_booking]
    described_class.config.tools.each do |tool|
      expect(tool.confirmable?).to eq(gated.include?(tool.name))
    end
  end

  it "is registered in the Agent Registry" do
    expect(ReAct::Agents::Registry.resolve("booking")).to eq(described_class)
  end
end
