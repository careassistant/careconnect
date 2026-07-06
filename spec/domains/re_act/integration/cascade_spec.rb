# frozen_string_literal: true

require "rails_helper"
require "dry/container/stub"

RSpec.describe "ReAct cascade (offline)", type: :model do
  let(:account) { create(:account) }
  let(:fence) { ReAct::Application::Signals::AtomicSignal::Fence.new }

  before do
    ReActScripted::Session.reset!
    ReActDemo::ArchiveTool.reset!
    ReAct::Container.enable_stubs!
    ReAct::Container.stub(:session_factory, ReActScripted::Session.factory)
    ReAct::Container.stub(
      :signal_factory,
      # rubocop:disable Lint/UnusedBlockArgument -- keyword contract RunAgent invokes with
      lambda do |root_chat_id:, run_at:|
        ReAct::Application::Signals::AtomicSignal.new(run_at:, fence:)
      end
      # rubocop:enable Lint/UnusedBlockArgument
    )
  end

  after { ReAct::Container.unstub }

  def script_two_level_archive
    ReActScripted::Session.script(
      "ReActDemo::OrchestratorAgent",
      [
        {tool: "demo", args: {"goal" => "Archive the city record for Berlin"}},
        {final: "Delegation complete: Berlin archived."}
      ]
    )
    ReActScripted::Session.script(
      "ReActDemo::DemoAgent",
      [
        {tool: "archive_city", args: {"city" => "Berlin"}},
        {final: "Archived Berlin."}
      ]
    )
  end

  it "cascades a grandchild-level gate suspension to a root envelope (spec assert 7, up-leg)" do
    script_two_level_archive
    chat = ReAct.spawn(ReActDemo::OrchestratorAgent, goal: "Archive Berlin", account:)

    envelope = ReAct.run(chat:, run_at: 1.0)

    child = chat.sub_chats.sole
    expect(envelope[:status]).to eq(:awaiting_confirmation)
    expect(envelope[:chat_id]).to eq(chat.id)
    expect(envelope[:pending_chat_id]).to eq(child.id)
    expect(envelope[:chain]).to eq(%w[demo_orchestrator demo])
    expect(envelope[:pending_tool]).to eq("archive_city")
    expect(envelope[:pending_args]).to eq({"city" => "Berlin"})
    expect(envelope[:options].map { |option| option[:value] }).to eq(%w[approve deny])

    expect(chat.reload.status).to eq("blocked")
    expect(child.reload.status).to eq("awaiting_confirmation")
    expect(ReActDemo::ArchiveTool.invocations).to be_empty
    # Both the delegation Action (parent) and the gated Action (child) stay pending:
    expect(chat.pending_tool_call.name).to eq("demo")
    expect(child.pending_tool_call.name).to eq("archive_city")
  end
end
