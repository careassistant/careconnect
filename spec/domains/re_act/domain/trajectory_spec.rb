# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::Trajectory do
  def steps_mod = ReAct::Domain::Steps

  def thought(text = "hm") = steps_mod::Thought.new(text:)
  def action(tool = "lookup") = steps_mod::Action.new(tool_name: tool)
  def obs(success: true, content: "ok") = steps_mod::Observation.new(content:, success:)
  def final(text = "done") = steps_mod::FinalAnswer.new(text:)

  def trajectory(*steps)
    described_class.new(goal: "test goal", depth: 0, steps:)
  end

  describe "#finished?" do
    it "is true only when the last step is a FinalAnswer" do
      expect(trajectory(thought, action, obs, final)).to be_finished
      expect(trajectory(thought, action, obs)).not_to be_finished
      expect(trajectory).not_to be_finished
    end
  end

  describe "#action_count" do
    it "counts only actions" do
      expect(trajectory(thought, action, obs, thought, action, obs).action_count).to eq(2)
    end
  end

  describe "#action_count_for" do
    it "counts only the named tool's actions" do
      t = trajectory(action("ask_user"), obs, action("lookup"), obs, action("ask_user"), obs)
      expect(t.action_count_for("ask_user")).to eq(2)
      expect(t.action_count_for("lookup")).to eq(1)
      expect(t.action_count_for("nope")).to eq(0)
    end
  end

  describe "#final_answer" do
    it "returns the final answer step or nil" do
      expect(trajectory(action, obs, final("42")).final_answer.text).to eq("42")
      expect(trajectory(action, obs).final_answer).to be_nil
    end
  end

  describe "#failure_streak" do
    it "counts trailing consecutive failed observations" do
      t = trajectory(action, obs(success: false), action, obs(success: false))
      expect(t.failure_streak).to eq(2)
    end

    it "is broken by a successful observation" do
      t = trajectory(action, obs(success: false), action, obs, action, obs(success: false))
      expect(t.failure_streak).to eq(1)
    end

    it "is zero on an empty or successful trajectory" do
      expect(trajectory.failure_streak).to eq(0)
      expect(trajectory(action, obs).failure_streak).to eq(0)
    end
  end

  describe "#failed_count_for" do
    it "counts failed observations paired to the named tool across the whole run" do
      t = trajectory(
        action("db"),
        obs(success: false),
        action("web"),
        obs,
        action("db"),
        obs(success: false)
      )
      expect(t.failed_count_for("db")).to eq(2)
      expect(t.failed_count_for("web")).to eq(0)
    end
  end

  describe "#violations" do
    it "is empty for a well-formed trajectory" do
      expect(trajectory(thought, action, obs, final).violations).to be_empty
    end

    it "flags an observation not following an action" do
      expect(trajectory(thought, obs).violations).to include(:observation_without_action)
      expect(trajectory(obs).violations).to include(:observation_without_action)
    end

    it "flags steps after a final answer" do
      expect(trajectory(final, thought).violations).to include(:steps_after_final_answer)
    end

    it "flags more than one pending action" do
      expect(trajectory(action, action).violations).to include(:multiple_pending_actions)
    end

    it "allows exactly one pending action (awaiting its observation)" do
      expect(trajectory(thought, action).violations).to be_empty
    end
  end

  describe "step type preservation" do
    it "preserves FinalAnswer instance identity (guards against union coercion to Thought)" do
      t = trajectory(thought, action, obs, final("complete"))
      expect(t.steps.last).to be_instance_of(steps_mod::FinalAnswer)
    end

    it "rejects invalid step types with Dry::Struct::Error" do
      expect do
        trajectory("not a step")
      end.to raise_error(Dry::Struct::Error)
    end
  end
end
