# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::CreateCustomer do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "clerk", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable (auto-runs, matches v3 trusted? true)" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    it "creates a Customer::Record and returns its code + summary" do
      expect do
        result = tool.call(context: tool_context, full_name: "Jane Doe")
        expect(result.value![:code]).to be_a(String)
        expect(result.value![:summary]).to match(/Jane Doe/)
      end.to change(Customer::Record, :count).by(1)
    end

    it "sets msisdn when phone is given" do
      tool.call(context: tool_context, full_name: "Jane Doe", phone: "+639171234567")
      expect(Customer::Record.last.msisdn).to eq("+639171234567")
    end

    it "broadcasts the created customer" do
      allow(tool).to receive(:broadcast_customer)
      tool.call(context: tool_context, full_name: "Jane Doe")
      expect(tool).to have_received(:broadcast_customer).with(an_instance_of(Customer::Record))
    end

    it "returns a failure for a duplicate phone" do
      existing = create(:customer_record, name: "Jane Doe", msisdn: "+639171234567")
      result   = tool.call(context: tool_context, full_name: "Jane Doe", phone: "+639171234567")
      expect(result).to eq(Failure[:tool_error, "phone already belongs to #{existing.full_name} (#{existing.code})"])
    end
  end
end
