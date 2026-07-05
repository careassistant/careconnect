# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::FailureBreaker do
  subject(:breaker) { described_class.new }

  let(:policy) { ReAct::Domain::Policy.new(max_consecutive_failures: 2, tool_failure_threshold: 2) }

  def steps_mod = ReAct::Domain::Steps

  def trajectory(*steps)
    ReAct::Domain::Trajectory.new(goal: "g", depth: 0, steps:)
  end

  def failed_call(tool = "db")
    [
      steps_mod::Action.new(tool_name: tool),
      steps_mod::Observation.new(content: "err", success: false)
    ]
  end

  describe "#check_run — run-level: the loop is thrashing" do
    it "stays closed under the threshold" do
      expect(breaker.check_run(trajectory(*failed_call), policy)).to be_success
    end

    it "opens at the threshold of trailing consecutive failures" do
      result = breaker.check_run(trajectory(*failed_call, *failed_call), policy)
      expect(result).to be_failure
      expect(result.failure.first).to eq(:circuit_open)
    end

    it "resets on an intervening success" do
      steps = [
        *failed_call,
        steps_mod::Action.new(tool_name: "db"),
        steps_mod::Observation.new(content: "ok"),
        *failed_call
      ]
      expect(breaker.check_run(trajectory(*steps), policy)).to be_success
    end
  end

  describe "#open_for? — per-tool: disable so the model reroutes" do
    it "opens per tool at its threshold regardless of position" do
      steps = [
        *failed_call("db"),
        steps_mod::Action.new(tool_name: "web"),
        steps_mod::Observation.new(content: "ok"),
        *failed_call("db")
      ]
      t     = trajectory(*steps)
      expect(breaker.open_for?("db", t, policy)).to be(true)
      expect(breaker.open_for?("web", t, policy)).to be(false)
    end
  end
end
