# frozen_string_literal: true

require "rails_helper"

# Commerce::ChatAgent files live in app/domains/commerce/ai_agents/ without a commerce/
# subdirectory, so Zeitwerk maps them as ChatAgent rather than Commerce::ChatAgent.
# Pre-define the namespace and load the files directly to work around the autoload mismatch.
module Commerce
  module ChatAgent
    module Tools; end
  end
end

ai_agents_dir = Rails.root.join("app/domains/commerce/ai_agents")
Kernel.load ai_agents_dir.join("chat_agent/tools/base.rb")
Kernel.load ai_agents_dir.join("chat_agent/tools/finalize_checkout.rb")

RSpec.describe Commerce::ChatAgent::Tools::FinalizeCheckout, type: :model do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  let!(:order) do
    create(:commerce_order, :checking_out, :with_service_item).tap do |o|
      o.update_column(:receipt_number, "ORD-2026-0010")
    end
  end

  describe "#execute" do
    context "when the order is in checking_out status" do
      it "transitions the order to completed" do
        expect do
          tool.execute(order_receipt_number: order.receipt_number)
        end.to change { order.reload.status }.from("checking_out").to("completed")
      end

      it "creates an invoice for the order" do
        expect do
          tool.execute(order_receipt_number: order.receipt_number)
        end.to change(Commerce::Invoice, :count).by(1)
      end

      it "associates the invoice with the order after completion" do
        tool.execute(order_receipt_number: order.receipt_number)
        expect(order.reload.invoice).to be_a(Commerce::Invoice)
      end

      it "includes the order receipt number in the success message" do
        result = tool.execute(order_receipt_number: order.receipt_number)
        expect(result).to include("Success")
        expect(result).to include(order.receipt_number)
      end

      it "includes the invoice receipt number in the success message" do
        result          = tool.execute(order_receipt_number: order.receipt_number)
        invoice_receipt = order.reload.invoice.receipt_number
        expect(result).to include(invoice_receipt)
      end
    end

    context "when the order is not in checking_out status" do
      let!(:draft_order) do
        create(:commerce_order).tap do |o|
          o.update_column(:receipt_number, "ORD-2026-0020")
        end
      end

      it "returns a failure message" do
        result = tool.execute(order_receipt_number: draft_order.receipt_number)
        expect(result).to include("Failure")
        expect(result).to include(draft_order.receipt_number)
        expect(result).to include("checking_out")
      end

      it "does not create an invoice" do
        expect do
          tool.execute(order_receipt_number: draft_order.receipt_number)
        end.not_to change(Commerce::Invoice, :count)
      end
    end

    context "when the order does not exist" do
      it "returns a failure message" do
        result = tool.execute(order_receipt_number: "ORD-0000-9999")
        expect(result).to include("Failure")
      end
    end
  end
end
