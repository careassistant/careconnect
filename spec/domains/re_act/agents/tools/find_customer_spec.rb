# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::FindCustomer do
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
    let!(:customer) { create(:customer_record, name: "Portia Mendez") }

    it "returns id, code, full_name, phone, email, patronage for each match" do
      result = tool.call(context: tool_context, query: "Portia")
      expect(result.value![:matches].first).to include(
        id: customer.id,
        code: customer.code,
        full_name: "Portia Mendez",
        phone: customer.msisdn,
        email: customer.email,
        patronage: :regular
      )
    end

    it "labels an anonymous today walk-in as :walkin" do
      create(:customer_record, name: "Patronage Walkin", email: nil, msisdn: nil)
      result = tool.call(context: tool_context, query: "Patronage Walkin")
      expect(result.value![:matches].first[:patronage]).to eq(:walkin)
    end

    it "excludes an anonymous customer created yesterday" do
      old    = travel_to(1.day.ago) { create(:customer_record, name: "Vordak Excluded", email: nil, msisdn: nil) }
      result = tool.call(context: tool_context, query: "Vordak")
      ids    = result.success? ? result.value![:matches].map { |m| m[:id] } : []
      expect(ids).not_to include(old.id)
    end

    it "prefers identified matches over anonymous walk-ins when both are present" do
      identified = create(:customer_record, name: "Merikus Regular")
      walkin     = create(:customer_record, name: "Merikus Walkin", email: nil, msisdn: nil)

      result = tool.call(context: tool_context, query: "Merikus")
      ids    = result.value![:matches].map { |m| m[:id] }
      expect(ids).to include(identified.id)
      expect(ids).not_to include(walkin.id)
    end

    it "caps at 5 matches and marks truncated" do
      7.times { |n| create(:customer_record, name: "Kellephon Person #{n}") }
      result = tool.call(context: tool_context, query: "Kellephon")
      expect(result.value![:matches].size).to eq(5)
      expect(result.value![:truncated]).to be true
    end

    it "returns a failure when nothing matches" do
      result = tool.call(context: tool_context, query: "nobody-xyz-zzz-999")
      expect(result).to eq(Failure[:tool_error, "no customer matches for 'nobody-xyz-zzz-999'"])
    end

    it "finds a customer by their code, independent of any name match" do
      result = tool.call(context: tool_context, query: customer.code)
      ids    = result.value![:matches].map { |m| m[:id] }
      expect(ids).to include(customer.id)
    end

    it "returns a failure for a malformed code that also matches no name" do
      result = tool.call(context: tool_context, query: "###not-a-real-code###")
      expect(result).to eq(Failure[:tool_error, "no customer matches for '###not-a-real-code###'"])
    end
  end
end
