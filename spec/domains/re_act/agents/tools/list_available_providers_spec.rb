# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::ListAvailableProviders do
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
    let!(:bob) { create(:provider_profile, name: "Bob Tan") }
    let!(:carl) { create(:customer_record, name: "Carl Walk-In") }

    it "returns id, code, full_name for every available provider" do
      result = tool.call(context: tool_context)
      names  = result.value![:providers].map { |p| p[:full_name] }
      expect(names).to contain_exactly("Alice Cruz", "Bob Tan")
      expect(result.value![:providers].first.keys).to contain_exactly(:id, :code, :full_name)
    end

    it "excludes a provider currently in session" do
      Calendar::Event.enqueue_and_start!(customer: carl, provider: alice, title: Customer.t(:appointment, name: carl.full_name))
      result = tool.call(context: tool_context)
      expect(result.value![:providers].map { |p| p[:full_name] }).to eq(["Bob Tan"])
    end

    it "returns a failure when every provider is in session" do
      other = create(:customer_record, name: "Maria Other")
      Calendar::Event.enqueue_and_start!(customer: carl, provider: alice, title: Customer.t(:appointment, name: carl.full_name))
      Calendar::Event.enqueue_and_start!(customer: other, provider: bob, title: Customer.t(:appointment, name: other.full_name))

      result = tool.call(context: tool_context)
      expect(result).to eq(Failure[:tool_error, "no providers currently available"])
    end
  end
end
