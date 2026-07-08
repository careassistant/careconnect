# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::MarkProviderLate do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "clerk", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is confirmable (gated, matches v2 trusted? false)" do
    expect(tool.confirmable?).to be(true)
  end

  describe "#preflight" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let(:good_preflight_args) { {"provider_code" => alice.code} }
    let(:bad_preflight_args) { {"provider_code" => "PZZZZZ"} }

    it_behaves_like "a preflighted confirmable tool"
  end

  describe "#call" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

    it "marks the provider late for today by default" do
      result = tool.call(context: tool_context, provider_code: alice.code)

      expect(result).to be_success
      expect(result.success[:date]).to eq(Date.current.iso8601)
      expect(Calendar::Event.exists?(owner: alice, title: Calendar::Event::LATE_MARKER_TITLE)).to be(true)
    end

    it "marks the provider late for an explicit date" do
      date   = 3.days.from_now.to_date
      result = tool.call(context: tool_context, provider_code: alice.code, date: date.iso8601)

      expect(result.success[:date]).to eq(date.iso8601)
    end

    it "broadcasts the provider" do
      allow(tool).to receive(:broadcast_provider)

      tool.call(context: tool_context, provider_code: alice.code)

      expect(tool).to have_received(:broadcast_provider).with(alice)
    end

    it "returns a failure for an unknown provider_code" do
      result = tool.call(context: tool_context, provider_code: "PZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no provider found for code 'PZZZZZ'"])
    end

    it "returns a failure for an unparseable date" do
      result = tool.call(context: tool_context, provider_code: alice.code, date: "not-a-date")
      expect(result).to eq(Failure[:tool_error, "could not parse date 'not-a-date'"])
    end

    describe "#confirmation_message" do
      it "names the provider and date when the provider resolves" do
        message = tool.confirmation_message({"provider_code" => alice.code})
        expect(message).to eq("Mark Alice Cruz late on #{Date.current.iso8601} — confirm?")
      end

      it "falls back to the port default for an unresolvable provider_code" do
        expect(tool.confirmation_message({"provider_code" => "PZZZZZ"}))
          .to eq("Mark provider late (provider code: PZZZZZ) — confirm?")
      end
    end
  end
end
