# frozen_string_literal: true

require "rails_helper"

# Live eval for ReActDemo::AskerAgent's elicitation policy (design §11.4): the
# real loop against mistral-small-latest through VCR cassettes, pinning the
# ask-vs-assume boundary. Re-record with:
#   RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec --tag mistral spec/domains/re_act/integration/elicitation_eval_spec.rb
RSpec.describe "ReAct elicitation eval", :mistral, :vcr do
  let(:account) { create(:account) }

  it "asks when the city is ambiguous" do
    chat     = ReAct.spawn(ReActDemo::AskerAgent, goal: "find the code for the city", account:)
    envelope = ReAct.run(chat:, run_at: 1.0)

    expect(envelope[:status]).to eq(:awaiting_input)
  end

  it "proceeds directly when the city is unambiguous" do
    chat     = ReAct.spawn(ReActDemo::AskerAgent, goal: "find the code for Paris", account:)
    envelope = ReAct.run(chat:, run_at: 1.0)

    expect(envelope[:status]).to eq(:completed)
  end
end
