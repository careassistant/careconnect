# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Container do
  it "resolves the breaker to the pure domain service" do
    expect(described_class.resolve(:breaker)).to be_a(ReAct::Domain::FailureBreaker)
  end

  it "resolves the registry to the class-name Resolver" do
    expect(described_class.resolve(:registry)).to be_a(ReAct::Agents::Resolver)
  end

  it "resolves the gate to the SuspendingGate" do
    expect(described_class.resolve(:gate)).to be_a(ReAct::Infrastructure::Gates::SuspendingGate)
  end

  it "resolves the projection to the AR-backed TrajectoryProjection" do
    expect(described_class.resolve(:projection)).to eq(ReAct::Infrastructure::Persistence::TrajectoryProjection)
  end

  it "resolves signal_factory to a RedisFenceSignal builder" do
    signal = described_class.resolve(:signal_factory).call(root_chat_id: 1, run_at: 1.0)
    expect(signal).to be_a(ReAct::Infrastructure::Signals::RedisFenceSignal)
  end

  it "resolves session_factory to the ActsAsChatSession builder" do
    expect(described_class.resolve(:session_factory)).to respond_to(:call)
  end

  it "resolves decision_applier" do
    expect(ReAct::Container[:decision_applier]).to be_a(ReAct::Application::ApplyDecision)
  end

  it "injects through ReAct::Import with constructor override as the test seam" do
    consumer_class = Class.new do
      include ReAct::Import["breaker"]
    end
    expect(consumer_class.new.breaker).to be_a(ReAct::Domain::FailureBreaker)
    expect(consumer_class.new(breaker: :fake).breaker).to eq(:fake)
  end
end
