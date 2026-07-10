# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::SessionAgent do
  it "answers .config with the expected name, model, tools, elicitation, and policy" do
    config = described_class.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("session")
    expect(config.model).to eq("mistral-small-latest")
    expect(config.tools.map(&:name)).to contain_exactly(
      "list_queue",
      "queue_customer",
      "cancel_queued_customer",
      "start_queued_session",
      "finish_session",
      "find_active_session",
      "find_service",
      "find_product",
      "add_item_to_order",
      "transfer_customer",
      "list_available_providers",
      "query"
    )
    expect(config.elicitation_prompt).to eq(ReAct::Elicitation::ZERO_BUDGET)
    expect(config.policy.max_steps).to eq(6)
  end

  it "gates cancel_queued_customer, start_queued_session, finish_session, and add_item_to_order, auto-runs the rest" do
    gated = %w[cancel_queued_customer start_queued_session finish_session add_item_to_order]
    described_class.config.tools.each do |tool|
      expect(tool.confirmable?).to eq(gated.include?(tool.name))
    end
  end

  it "is registered in the Agent Registry" do
    expect(ReAct::Agents::Registry.resolve("session")).to eq(described_class)
  end
end
