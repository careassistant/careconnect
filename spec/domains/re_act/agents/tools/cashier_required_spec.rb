# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::CashierRequired do
  let(:includer) { Class.new { include ReAct::Tools::CashierRequired } }
  let(:tool) { includer.new }
  let(:account) { create(:account) }
  let(:chat) { instance_double(ReAct::Chat, account: account) }
  let(:context) { ReAct::Domain::Ports::ToolContext.new(chat:, user: nil, agent_name: "session", depth: 1) }

  describe "#allowed?" do
    it "is true when the account has an open cashier" do
      create(:commerce_cashier, account:)
      expect(tool.allowed?(context)).to be(true)
    end

    it "is false when the account has no open cashier" do
      expect(tool.allowed?(context)).to be(false)
    end

    it "is false when the account's cashier is closed" do
      create(:commerce_cashier, :closed, account:)
      expect(tool.allowed?(context)).to be(false)
    end
  end
end
