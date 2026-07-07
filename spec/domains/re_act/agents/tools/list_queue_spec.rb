# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::ListQueue do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "session", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable (read-only)" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    it "returns an empty queue when nobody is waiting" do
      result = tool.call(context: tool_context)

      expect(result).to be_success
      expect(result.success).to eq(queue: [], total_waiting: 0)
    end

    it "lists queued customers oldest-first with wait time, session/provider details" do
      carl  = create(:customer_record, name: "Carl Walkin")
      alice = create(:provider_profile, name: "Alice Cruz")
      older = Calendar::Event.enqueue!(customer: carl, provider: alice)
      older.update!(starts_at: 20.minutes.ago)
      newer = Calendar::Event.enqueue!(customer: create(:customer_record, name: "Dana Later"), provider: Organization.current)
      newer.update!(starts_at: 5.minutes.ago)

      result = tool.call(context: tool_context)

      expect(result).to be_success
      expect(result.success[:total_waiting]).to eq(2)
      expect(result.success[:queue].map { |entry| entry[:session_code] }).to eq([older.hashid, newer.hashid])

      first = result.success[:queue].first
      expect(first[:customer_code]).to eq(carl.code)
      expect(first[:customer_name]).to eq(carl.full_name)
      expect(first[:provider_code]).to eq(alice.code)
      expect(first[:provider_name]).to eq(alice.full_name)
      expect(first[:waiting_minutes]).to be >= 20

      second = result.success[:queue].second
      expect(second[:provider_code]).to be_nil
      expect(second[:provider_name]).to be_nil
    end

    it "excludes customers who are already in-session or finished" do
      carl  = create(:customer_record, name: "Carl Walkin")
      alice = create(:provider_profile, name: "Alice Cruz")
      event = Calendar::Event.enqueue!(customer: carl, provider: alice)
      event.status_in_session!

      result = tool.call(context: tool_context)

      expect(result.success).to eq(queue: [], total_waiting: 0)
    end
  end
end
