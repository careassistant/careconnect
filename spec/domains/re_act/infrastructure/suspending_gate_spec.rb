# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Gates::SuspendingGate do
  subject(:gate) { described_class.new }

  let(:action) { ReAct::Domain::Steps::Action.new(tool_name: "archive") }

  def tool(confirmable)
    Class.new(ReAct::Domain::Ports::Tool) do
      define_method(:confirmable?) { confirmable }
    end.new
  end

  def policy(mode) = ReAct::Domain::Policy.new(confirmation_mode: mode)

  # {[mode, confirmable?] => decision} — spec §9.2 / design §4.5
  {
    [:never, true] => :proceed,
    [:never, false] => :proceed,
    [:confirmable_tools, true] => :suspend,
    [:confirmable_tools, false] => :proceed,
    [:all_actions, true] => :suspend,
    [:all_actions, false] => :suspend
  }.each do |(mode, confirmable), expected|
    it "decides #{expected} for mode=#{mode} confirmable=#{confirmable}" do
      expect(gate.decision(action:, tool: tool(confirmable), policy: policy(mode))).to eq(expected)
    end
  end
end
