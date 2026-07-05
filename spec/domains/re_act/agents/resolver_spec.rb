# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Agents::Resolver do
  subject(:resolver) { described_class.new }

  let(:account) { create(:account) }

  def chat_for(agent) = ReAct::Chat.create!(account:, goal: "g", status: :pending, agent:)

  it "resolves the chat's agent class name to its config" do
    config = resolver.agent_config_for(chat_for("ReActDemo::DemoAgent"))
    expect(config).to be(ReActDemo::DemoAgent.config)
  end

  it "raises NameError for an unknown class name (mis-tagged chat = bug)" do
    expect { resolver.agent_config_for(chat_for("NoSuchAgent")) }.to raise_error(NameError)
  end

  it "raises NoMethodError for a class without .config" do
    expect { resolver.agent_config_for(chat_for("String")) }.to raise_error(NoMethodError)
  end
end
