# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::UpdateCustomer do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "clerk", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is confirmable (gated, matches v3 trusted? false)" do
    expect(tool.confirmable?).to be(true)
  end

  describe "#preflight" do
    let!(:john) { create(:customer_record, name: "John Smith") }
    let(:good_preflight_args) { {"customer_code" => john.code} }
    let(:bad_preflight_args) { {"customer_code" => "CZZZZZ"} }

    it_behaves_like "a preflighted confirmable tool"
  end

  describe "#call" do
    let!(:john) { create(:customer_record, name: "John Smith") }

    it "updates full_name and returns changed_fields" do
      result = tool.call(context: tool_context, customer_code: john.code, full_name: "John Doe")
      expect(result.value![:changed_fields]).to include("full_name")
      expect(john.reload.full_name).to eq("John Doe")
    end

    it "updates phone and email when given" do
      tool.call(context: tool_context, customer_code: john.code, phone: "+639179999999", email: "jd@example.com")
      john.reload
      expect(john.msisdn).to eq("+639179999999")
      expect(john.email).to eq("jd@example.com")
    end

    it "broadcasts the updated customer" do
      allow(tool).to receive(:broadcast_customer)
      tool.call(context: tool_context, customer_code: john.code, full_name: "John Doe")
      expect(tool).to have_received(:broadcast_customer).with(john)
    end

    it "returns a failure for an unknown customer_code" do
      result = tool.call(context: tool_context, customer_code: "CZZZZZ", full_name: "anything")
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'CZZZZZ'"])
    end

    it "returns a failure instead of raising for a malformed (unhashable) customer_code" do
      result = tool.call(context: tool_context, customer_code: "Cnor9", full_name: "anything")
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'Cnor9'"])
    end

    it "returns a failure when nothing changed" do
      result = tool.call(context: tool_context, customer_code: john.code)
      expect(result).to eq(Failure[:tool_error, "no changes given"])
    end
  end
end
