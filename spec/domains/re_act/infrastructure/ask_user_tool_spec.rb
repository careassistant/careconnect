# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Tools::AskUserTool do
  include Dry::Monads[:result]

  let(:root) { instance_double(ReAct::Chat, id: 1) }
  let(:chat) { instance_double(ReAct::Chat, id: 7, root:) }
  let(:context) do
    ReAct::Domain::Ports::ToolContext.new(chat:, user: :user, agent_name: "asker", depth: 0)
  end

  it_behaves_like "a ReAct tool port" do
    let(:tool) { described_class.new }
    let(:tool_context) { context }
  end

  it "is never confirmable and not a delegation" do
    expect(described_class.new.confirmable?).to be(false)
    expect(described_class.new.delegation?).to be(false)
  end

  it "declares itself an elicitation tool — the adapter's ask_budget hook" do
    expect(described_class.new.elicitation?).to be(true)
  end

  it "returns an awaiting_input suspension pointing at the asking chat itself" do
    result = described_class.new.call(context:, question: "Which city?", options: %w[Paris Berlin])

    expect(result).to eq(
      Success(
        ReAct::Domain::RunOutcome::Suspended.new(
          chat_id: 1, reason: :awaiting_input, pending_chat_id: 7
        )
      )
    )
  end
end
