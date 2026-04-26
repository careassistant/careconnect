# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::ChatAgent::Tools, type: :model do
  let!(:account) { create(:account) }
  let!(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let!(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }

  describe "tools registration" do
    let(:agent) { Commerce::ChatAgent.new(chat: chat) }
    let(:tool_classes) { agent.chat.to_llm.tools.values.map(&:class) }

    it "includes AddLineItem" do
      expect(tool_classes).to include(Commerce::ChatAgent::Tools::AddLineItem)
    end

    it "includes VoidLineItem" do
      expect(tool_classes).to include(Commerce::ChatAgent::Tools::VoidLineItem)
    end

    it "includes FinalizeCheckout" do
      expect(tool_classes).to include(Commerce::ChatAgent::Tools::FinalizeCheckout)
    end

    it "includes VoidOrder in the Commerce ChatAgent tools array" do
      expect(tool_classes).to include(Commerce::ChatAgent::Tools::VoidOrder)
    end
  end
end
