# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::Policy do
  it "carries the spec §4.4 defaults" do
    policy = described_class.new
    expect(policy.max_steps).to eq(10)
    expect(policy.max_depth).to eq(2)
    expect(policy.ask_budget).to eq(2)
    expect(policy.step_timeout).to eq(60)
    expect(policy.max_consecutive_failures).to eq(3)
    expect(policy.tool_failure_threshold).to eq(2)
    expect(policy.confirmation_mode).to eq(:confirmable_tools)
    expect(policy.confirmation_ttl).to eq(86_400)
  end

  it "rejects unknown confirmation modes" do
    expect { described_class.new(confirmation_mode: :sometimes) }
      .to raise_error(Dry::Struct::Error)
  end
end
