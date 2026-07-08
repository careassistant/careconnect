# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::FindService do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "clerk", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    it "returns matches with code, name, price_cents, currency" do
      haircut = create(:catalog_service, name: "Haircut Premium")
      result  = tool.call(context: tool_context, query: "Haircut")

      expect(result.value![:matches].first).to include(
        code: haircut.code, name: "Haircut Premium", price_cents: haircut.price_cents, currency: haircut.price_currency
      )
    end

    it "returns a failure when nothing matches" do
      result = tool.call(context: tool_context, query: "nonexistent-service-zzz")
      expect(result).to eq(Failure[:tool_error, "no service matches for 'nonexistent-service-zzz'"])
    end
  end
end
