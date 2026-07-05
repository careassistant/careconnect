# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Container do
  it "resolves the breaker to the pure domain service" do
    expect(described_class.resolve(:breaker)).to be_a(ReAct::Domain::FailureBreaker)
  end

  %i[registry session_factory signal_factory].each do |key|
    it "holds a Phase 3 placeholder for #{key}" do
      expect { described_class.resolve(key) }
        .to raise_error(NotImplementedError, /Phase 3/)
    end
  end

  it "resolves the gate to the SuspendingGate" do
    expect(described_class.resolve(:gate)).to be_a(ReAct::Infrastructure::Gates::SuspendingGate)
  end

  it "resolves the projection to the AR-backed TrajectoryProjection" do
    expect(described_class.resolve(:projection)).to eq(ReAct::Infrastructure::Persistence::TrajectoryProjection)
  end

  it "injects through ReAct::Import with constructor override as the test seam" do
    consumer_class = Class.new do
      include ReAct::Import["breaker"]
    end
    expect(consumer_class.new.breaker).to be_a(ReAct::Domain::FailureBreaker)
    expect(consumer_class.new(breaker: :fake).breaker).to eq(:fake)
  end
end
