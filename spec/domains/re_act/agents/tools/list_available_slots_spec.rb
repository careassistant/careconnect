# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::ListAvailableSlots do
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
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 12, slots: 1) }

    it "returns every open hourly slot within the working hour block" do
      result = tool.call(context: tool_context, provider_code: alice.code, date: monday.iso8601)
      expect(result.value![:provider_code]).to eq(alice.code)
      expect(result.value![:slots]).to eq([9, 10, 11].map { |h| monday.in_time_zone.change(hour: h).iso8601 })
    end

    it "excludes a slot already at capacity" do
      Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
      result = tool.call(context: tool_context, provider_code: alice.code, date: monday.iso8601)
      expect(result.value![:slots]).not_to include(monday.in_time_zone.change(hour: 10).iso8601)
    end

    it "returns a failure for an unknown provider_code" do
      result = tool.call(context: tool_context, provider_code: "PZZZZZ", date: monday.iso8601)
      expect(result).to eq(Failure[:tool_error, "no provider found for code 'PZZZZZ'"])
    end

    it "returns a failure for an unparseable date" do
      result = tool.call(context: tool_context, provider_code: alice.code, date: "not a date")
      expect(result).to eq(Failure[:tool_error, "'not a date' is not a valid ISO8601 date"])
    end

    it "returns a failure when the provider has no working hours that weekday" do
      tuesday = monday + 1.day
      result  = tool.call(context: tool_context, provider_code: alice.code, date: tuesday.iso8601)
      expect(result).to eq(Failure[:tool_error, "provider has no working hours on #{tuesday.iso8601}"])
    end

    it "returns a failure when every hour is at capacity" do
      [9, 10, 11].each { |h| Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: h)) }
      result = tool.call(context: tool_context, provider_code: alice.code, date: monday.iso8601)
      expect(result).to eq(Failure[:tool_error, "no open slots for #{monday.iso8601}"])
    end
  end
end
