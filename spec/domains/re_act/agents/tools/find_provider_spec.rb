# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::FindProvider do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

    it "returns matches with id, code, full_name, currently_busy, next_free_at" do
      result = tool.call(context: tool_context, query: "Alice")
      expect(result).to be_success
      expect(result.value![:matches].first).to include(
        id: alice.id, code: alice.code, full_name: "Alice Cruz", currently_busy: false, next_free_at: nil
      )
    end

    it "marks currently_busy: true when the provider has an in_session event" do
      customer = create(:customer_record, name: "Bob Patient")
      Calendar::Event.enqueue_and_start!(customer:, provider: alice, title: "Walk-in")

      result = tool.call(context: tool_context, query: "Alice")
      expect(result.value![:matches].first[:currently_busy]).to be true
      expect(result.value![:matches].first[:next_free_at]).to be_present
    end

    it "resolves an exact provider code directly, skipping the hybrid search" do
      expect(Provider::Profile).not_to receive(:hybrid_search)
      result = tool.call(context: tool_context, query: alice.code)
      expect(result.value![:matches].size).to eq(1)
    end

    it "returns a failure when nothing matches" do
      result = tool.call(context: tool_context, query: "nobody-providers-zzz")
      expect(result).to eq(Failure[:tool_error, "no matches for provider 'nobody-providers-zzz'"])
    end
  end
end
