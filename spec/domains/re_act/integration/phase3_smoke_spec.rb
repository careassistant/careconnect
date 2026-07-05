# frozen_string_literal: true

require "rails_helper"

# Live smoke for ReAct Phase 3 (design §5): the real loop against
# mistral-small-latest through VCR cassettes. Re-record with:
#   RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec --tag mistral spec/domains/re_act/integration/phase3_smoke_spec.rb
RSpec.describe "ReAct Phase 3 smoke", :mistral, :vcr do
  let(:account) { create(:account) }

  before { ReActDemo::ArchiveTool.reset! }

  after { ReAct::Infrastructure::Signals::RedisFenceSignal.clear!(@chat_id) if @chat_id }

  it "completes a lookup run end to end" do
    chat     = ReAct.spawn(
      ReActDemo::DemoAgent,
      goal: "What is the internal code for Paris? Use your lookup tool, then answer.",
      account:
    )
    @chat_id = chat.id

    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(envelope[:chat_id]).to eq(chat.id)
    expect(envelope[:message]).to include("ZX-99")
    expect(chat.reload.status).to eq("completed")

    trajectory = ReAct::Infrastructure::Persistence::TrajectoryProjection.from(chat)
    expect(trajectory).to be_finished
    classes    = trajectory.steps.map(&:class)
    expect(classes).to include(
      ReAct::Domain::Steps::Action,
      ReAct::Domain::Steps::Observation,
      ReAct::Domain::Steps::FinalAnswer
    )
    expect(chat.messages.where(role: "tool").pluck(:tool_success)).to all(be(true))
  end

  it "parks awaiting_confirmation before the confirmable tool executes" do
    chat     = ReAct.spawn(
      ReActDemo::DemoAgent,
      goal: "Archive the city record for Berlin using your archive_city tool.",
      account:
    )
    @chat_id = chat.id

    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:awaiting_confirmation)
    expect(envelope[:chat_id]).to eq(chat.id)
    expect(envelope[:pending_chat_id]).to eq(chat.id)
    expect(envelope[:options].map { |option| option[:value] }).to eq(%w[approve deny])
    expect(chat.reload.status).to eq("awaiting_confirmation")
    expect(ReActDemo::ArchiveTool.invocations).to be_empty
    # The gate's marker row stays unstamped, so the Action is still pending:
    trajectory = ReAct::Infrastructure::Persistence::TrajectoryProjection.from(chat)
    expect(trajectory.steps.last).to be_a(ReAct::Domain::Steps::Action)
  end
end
