# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::AddItemToOrder do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:account) { create(:account) }
  let(:chat) { instance_double(ReAct::Chat, account: account) }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat:, user: nil, agent_name: "session", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is confirmable (gated, matches v2 cashier_required?/trusted? true)" do
    expect(tool.confirmable?).to be(true)
  end

  describe "#allowed?" do
    it "is true with an open cashier for the chat's account" do
      create(:commerce_cashier, account:)
      expect(tool.allowed?(tool_context)).to be(true)
    end

    it "is false without an open cashier" do
      expect(tool.allowed?(tool_context)).to be(false)
    end
  end

  describe "#preflight" do
    let!(:order) { create(:commerce_order, status: :draft) }
    let!(:gel) { create(:catalog_product, name: "Gel Polish") }
    let(:good_preflight_args) { {"order_code" => order.hashid, "product_codes" => [gel.code]} }
    let(:bad_preflight_args) { {"order_code" => "OZZZZZ", "product_codes" => [gel.code]} }

    it_behaves_like "a preflighted confirmable tool"

    it "rejects a terminal order" do
      completed = create(:commerce_order, :completed)
      expect(tool.preflight("order_code" => completed.hashid, "product_codes" => [gel.code]))
        .to match(/not modifiable/)
    end

    it "rejects unknown catalog codes" do
      expect(tool.preflight("order_code" => order.hashid, "service_codes" => ["SVC-ZZZZ"]))
        .to match(/no service found/)
    end
  end

  describe "#call" do
    let!(:order) { create(:commerce_order, status: :draft) }
    let!(:massage) { create(:catalog_service, name: "Massage") }
    let!(:gel) { create(:catalog_product, name: "Gel Polish") }

    it "adds services and products to the order" do
      result = tool.call(
        context: tool_context, order_code: order.hashid, service_codes: [massage.code], product_codes: [gel.code]
      )

      expect(result).to be_success
      expect(order.reload.line_items.map(&:description)).to contain_exactly("Massage", "Gel Polish")
      expect(result.success[:total_cents]).to eq(order.total_cents)
    end

    it "applies unit_qty to every item added in the call" do
      tool.call(context: tool_context, order_code: order.hashid, product_codes: [gel.code], unit_qty: 3)

      expect(order.reload.line_items.sole.unit_qty).to eq(3)
    end

    it "broadcasts the order" do
      allow(tool).to receive(:broadcast_order)

      tool.call(context: tool_context, order_code: order.hashid, service_codes: [massage.code])

      expect(tool).to have_received(:broadcast_order).with(order)
    end

    it "returns a failure for an unknown order_code" do
      result = tool.call(context: tool_context, order_code: "OZZZZZ", service_codes: [massage.code])
      expect(result).to eq(Failure[:tool_error, "no order found for code 'OZZZZZ'"])
    end

    it "returns a failure instead of raising for a malformed (unhashable) order_code" do
      result = tool.call(context: tool_context, order_code: "Onor9", service_codes: [massage.code])
      expect(result).to eq(Failure[:tool_error, "no order found for code 'Onor9'"])
    end

    it "returns a failure when the order is terminal (not modifiable)" do
      completed = create(:commerce_order, :completed)
      result    = tool.call(context: tool_context, order_code: completed.hashid, service_codes: [massage.code])
      expect(result).to eq(Failure[:tool_error, "order '#{completed.hashid}' is completed, not modifiable"])
    end

    it "returns a failure when neither service_codes nor product_codes are given" do
      result = tool.call(context: tool_context, order_code: order.hashid)
      expect(result).to eq(Failure[:tool_error, "no service_codes or product_codes given"])
    end

    it "returns a failure for an unknown service code" do
      result = tool.call(context: tool_context, order_code: order.hashid, service_codes: ["SVC-ZZZZ"])
      expect(result).to eq(Failure[:tool_error, "no service found for code(s): SVC-ZZZZ"])
    end

    it "returns a failure for an unknown product code" do
      result = tool.call(context: tool_context, order_code: order.hashid, product_codes: ["PRD-ZZZZ"])
      expect(result).to eq(Failure[:tool_error, "no product found for code(s): PRD-ZZZZ"])
    end

    describe "#confirmation_message" do
      it "names the items and order when both resolve" do
        message = tool.confirmation_message({"order_code" => order.hashid, "service_codes" => [massage.code]})
        expect(message).to eq("Add Massage to order #{order.hashid} — confirm?")
      end

      it "falls back to the port default for an unresolvable order_code" do
        message = tool.confirmation_message({"order_code" => "OZZZZZ", "service_codes" => [massage.code]})
        expect(message).to eq("Add item to order (order code: OZZZZZ, service codes: [\"#{massage.code}\"]) — confirm?")
      end
    end
  end
end
