# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::Signals::AtomicSignal do
  let(:fence) { described_class::Fence.new }

  it "defaults to :run and acquires an untouched fence" do
    signal = described_class.new(run_at: 1.0, fence:)
    expect(signal.acquire).to be_success
    expect(signal.status).to eq(:run)
  end

  it "carries user intent: pause! and halt!" do
    signal = described_class.new(run_at: 1.0, fence:)
    signal.pause!
    expect(signal.status).to eq(:pause)
    signal.halt!
    expect(signal.status).to eq(:halt)
    signal.run!
    expect(signal.status).to eq(:run)
  end

  it "refuses acquisition when a newer run holds the fence (stale delivery)" do
    described_class.new(run_at: 2.0, fence:).acquire
    stale  = described_class.new(run_at: 1.0, fence:)
    result = stale.acquire
    expect(result).to be_failure
    expect(result.failure).to eq([:interrupted, "superseded"])
  end

  it "reports :superseded mid-run once a newer token appears — intent is irrelevant" do
    signal = described_class.new(run_at: 1.0, fence:)
    signal.acquire
    signal.pause!
    described_class.new(run_at: 2.0, fence:).acquire
    expect(signal.status).to eq(:superseded)
  end

  it "re-acquires with an equal token (a retry keeps its original run_at, spec §8.1)" do
    described_class.new(run_at: 1.0, fence:).acquire
    expect(described_class.new(run_at: 1.0, fence:).acquire).to be_success
  end
end
