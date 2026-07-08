# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::MarkProviderUnavailable do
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
    let(:good_preflight_args) { {"provider_code" => alice.code, "reason" => "sick"} }
    let(:bad_preflight_args) { {"provider_code" => "PZZZZZ", "reason" => "sick"} }

    it_behaves_like "a preflighted confirmable tool"

    it "rejects an invalid reason before the provider lookup" do
      expect(tool.preflight("provider_code" => alice.code, "reason" => "vacation")).to match(/invalid reason/)
    end
  end

  describe "#call" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

    it "marks the provider unavailable for today by default" do
      result = tool.call(context: tool_context, provider_code: alice.code, reason: "sick")

      expect(result).to be_success
      expect(result.success[:reason]).to eq("sick")
      expect(alice.unavailable_on?(Date.current)).to be(true)
    end

    it "accepts an uppercase/mixed-case reason" do
      result = tool.call(context: tool_context, provider_code: alice.code, reason: "Emergency_Leave")
      expect(result.success[:reason]).to eq("emergency_leave")
    end

    it "broadcasts the provider" do
      allow(tool).to receive(:broadcast_provider)

      tool.call(context: tool_context, provider_code: alice.code, reason: "absent")

      expect(tool).to have_received(:broadcast_provider).with(alice)
    end

    it "returns a failure for an unknown provider_code" do
      result = tool.call(context: tool_context, provider_code: "PZZZZZ", reason: "sick")
      expect(result).to eq(Failure[:tool_error, "no provider found for code 'PZZZZZ'"])
    end

    it "returns a failure for an invalid reason" do
      result = tool.call(context: tool_context, provider_code: alice.code, reason: "vacation")
      expect(result).to eq(
        Failure[:tool_error, "invalid reason 'vacation' — must be one of: absent, sick, emergency_leave"]
      )
    end

    it "returns a failure for an unparseable date" do
      result = tool.call(context: tool_context, provider_code: alice.code, reason: "sick", date: "not-a-date")
      expect(result).to eq(Failure[:tool_error, "could not parse date 'not-a-date'"])
    end

    describe "#confirmation_message" do
      it "names the provider, reason, and date when the provider resolves" do
        message = tool.confirmation_message({"provider_code" => alice.code, "reason" => "sick"})
        expect(message).to eq("Mark Alice Cruz Sick on #{Date.current.iso8601} — confirm?")
      end

      it "falls back to the port default for an invalid reason" do
        message = tool.confirmation_message({"provider_code" => alice.code, "reason" => "vacation"})
        expect(message).to eq("Mark provider unavailable (provider code: #{alice.code}, reason: vacation) — confirm?")
      end
    end
  end
end
