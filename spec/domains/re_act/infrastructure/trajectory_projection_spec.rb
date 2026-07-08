# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Persistence::TrajectoryProjection do
  let(:account) { create(:account) }
  let(:chat) { ReAct::Chat.create!(account:, goal: "find the code", status: :pending, depth: 0) }

  def steps_mod = ReAct::Domain::Steps

  def add_action(thought: "checking", tool: "lookup", args: {"city" => "Paris"}, id: SecureRandom.hex(4))
    message = chat.messages.create!(role: "assistant", content: thought)
    message.tool_calls.create!(tool_call_id: id, name: tool, arguments: args)
  end

  def add_observation(tool_call, content: "ok", success: true)
    chat.messages.create!(role: "tool", content:, parent_tool_call: tool_call, tool_success: success)
  end

  it "projects an empty chat to an empty trajectory carrying goal and depth" do
    trajectory = described_class.from(chat)
    expect(trajectory.goal).to eq("find the code")
    expect(trajectory.depth).to eq(0)
    expect(trajectory.steps).to be_empty
  end

  it "maps a full run: user skipped, thought+action, observation, final answer" do
    chat.messages.create!(role: "user", content: "find the code")
    tool_call = add_action
    add_observation(tool_call, content: "code is ZX-99")
    chat.messages.create!(role: "assistant", content: "The code is ZX-99.")

    steps = described_class.from(chat).steps
    expect(steps.map(&:class)).to eq(
      [steps_mod::Thought, steps_mod::Action, steps_mod::Observation, steps_mod::FinalAnswer]
    )
    expect(steps[1].tool_name).to eq("lookup")
    expect(steps[2].success).to be(true)
    expect(described_class.from(chat)).to be_finished
  end

  it "maps tool_success false to a failed observation (breaker food)" do
    tool_call = add_action
    add_observation(tool_call, content: "no rows matched", success: false)

    steps = described_class.from(chat).steps
    expect(steps.last).to be_a(steps_mod::Observation)
    expect(steps.last.success).to be(false)
  end

  it "skips unstamped (tool_success nil) tool rows — the gated Action stays pending" do
    tool_call = add_action(thought: "archiving")
    chat.messages.create!(role: "tool", content: "awaiting confirmation", parent_tool_call: tool_call, tool_success: nil)

    steps = described_class.from(chat).steps
    expect(steps.map(&:class)).to eq([steps_mod::Thought, steps_mod::Action])
  end

  it "omits the Thought when the assistant preamble is blank (terse models)" do
    message = chat.messages.create!(role: "assistant", content: "")
    message.tool_calls.create!(tool_call_id: "t-terse", name: "lookup", arguments: {})

    steps = described_class.from(chat).steps
    expect(steps.map(&:class)).to eq([steps_mod::Action])
  end

  it "skips a blank tool-call-less assistant row as ruby_llm's transient placeholder" do
    chat.messages.create!(role: "assistant", content: "")

    steps = described_class.from(chat).steps
    expect(steps).to be_empty
  end

  it "maps a mid-transcript assistant message without tools to a Thought, not a FinalAnswer" do
    chat.messages.create!(role: "assistant", content: "let me think")
    tool_call = add_action
    add_observation(tool_call)

    steps = described_class.from(chat).steps
    expect(steps.first).to be_a(steps_mod::Thought)
    expect(described_class.from(chat)).not_to be_finished
  end

  it "surfaces invariant violations for corrupt history (observation before any action)" do
    chat.messages.create!(role: "tool", content: "orphan", tool_success: true)
    trajectory = described_class.from(chat)
    expect(trajectory.valid?).to be(false)
    expect(trajectory.violations).to include(:observation_without_action)
  end

  it "builds the final answer from content_raw when the schema'd turn left content blank" do
    chat.messages.create!(
      role: "assistant",
      content: nil,
      content_raw: {"message" => "Paris is ZX-99", "confidence" => 0.92}
    )

    steps = described_class.from(chat).steps
    expect(steps.map(&:class)).to eq([steps_mod::FinalAnswer])
    expect(steps.first.text).to eq("Paris is ZX-99")
    expect(steps.first.data).to eq({"confidence" => 0.92})
  end

  it "falls back to the raw JSON as text when the schema omits a message field" do
    chat.messages.create!(role: "assistant", content: nil, content_raw: {"confidence" => 0.5})

    final = described_class.from(chat).steps.first
    expect(final.text).to eq({"confidence" => 0.5}.to_json)
    expect(final.data).to eq({"confidence" => 0.5})
  end

  it "does not let a tagged confirmation message steal the FinalAnswer slot from the real last answer" do
    chat.messages.create!(role: "user", content: "find the code")
    tool_call = add_action
    add_observation(tool_call, content: "code is ZX-99")
    chat.messages.create!(role: "assistant", content: "The code is ZX-99.")
    chat.messages.create!(role: "assistant", content: "wants to run archive", kind: "confirmation")

    trajectory = described_class.from(chat)
    expect(trajectory.steps.map(&:class)).to eq(
      [steps_mod::Thought, steps_mod::Action, steps_mod::Observation, steps_mod::FinalAnswer]
    )
    expect(trajectory.steps.last.text).to eq("The code is ZX-99.")
    expect(trajectory).to be_finished
  end

  describe "multi-turn scoping (a reused chat's earlier turns don't leak into the current one)" do
    it "excludes a finished prior turn's steps once a new user turn has started" do
      chat.messages.create!(role: "user", content: "find the code")
      tool_call = add_action
      add_observation(tool_call, content: "code is ZX-99")
      chat.messages.create!(role: "assistant", content: "The code is ZX-99.")

      chat.update!(goal: "find another code")
      chat.messages.create!(role: "user", content: "find another code")

      trajectory = described_class.from(chat)
      expect(trajectory.steps).to be_empty
      expect(trajectory).not_to be_finished
    end

    it "counts only the current turn's tool calls toward the budget after a reuse" do
      chat.messages.create!(role: "user", content: "find the code")
      first_call = add_action
      add_observation(first_call, content: "code is ZX-99")
      chat.messages.create!(role: "assistant", content: "The code is ZX-99.")

      chat.update!(goal: "find another code")
      chat.messages.create!(role: "user", content: "find another code")
      add_action(tool: "lookup2")

      expect(described_class.from(chat).action_count).to eq(1)
    end

    it "ignores a tagged decision reply (ReAct.rb#record_decision) as a turn anchor" do
      chat.messages.create!(role: "user", content: "find the code")
      tool_call = add_action
      add_observation(tool_call, content: "code is ZX-99")
      chat.messages.create!(role: "assistant", content: "The code is ZX-99.")
      chat.messages.create!(role: "user", content: "approve", kind: "decision")

      trajectory = described_class.from(chat)
      expect(trajectory.steps.last).to be_a(steps_mod::FinalAnswer)
      expect(trajectory.steps.last.text).to eq("The code is ZX-99.")
    end
  end

  it "falls back to the raw JSON as text when the schema'd message field is blank, not just absent" do
    chat.messages.create!(role: "assistant", content: nil, content_raw: {"message" => "", "confidence" => 0.5})

    final = described_class.from(chat).steps.first
    expect(final.text).to eq({"message" => "", "confidence" => 0.5}.to_json)
    expect(final.data).to eq({"confidence" => 0.5})
  end
end
