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
Kernel.load ai_agents_dir.join("chat_agent/tools/add_line_item.rb")

RSpec.describe Commerce::ChatAgent::Tools::AddLineItem, type: :model do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  let!(:catalog_item) { create(:catalog_service) }
  let!(:order) do
    create(:commerce_order, :checking_out, :with_service_item).tap do |o|
      o.update_column(:receipt_number, "ORD-2026-0001")
    end
  end

  describe "#execute" do
    context "when the order is in checking_out status" do
      it "adds a line item to the order" do
        expect do
          tool.execute(
            order_receipt_number: order.receipt_number,
            catalog_item_code: catalog_item.code
          )
        end.to change { order.reload.line_items.count }.by(1)
      end

      it "returns a success message" do
        result = tool.execute(
          order_receipt_number: order.receipt_number,
          catalog_item_code: catalog_item.code
        )
        expect(result).to include("Success")
        expect(result).to include(catalog_item.name)
        expect(result).to include(order.receipt_number)
      end

      it "uses the catalog item name as description by default" do
        tool.execute(
          order_receipt_number: order.receipt_number,
          catalog_item_code: catalog_item.code
        )
        added_item = order.reload.line_items.last
        expect(added_item.description).to eq(catalog_item.name)
      end

      it "uses the provided description override instead of catalog item name" do
        tool.execute(
          order_receipt_number: order.receipt_number,
          catalog_item_code: catalog_item.code,
          description: "Custom description"
        )
        added_item = order.reload.line_items.last
        expect(added_item.description).to eq("Custom description")
      end

      it "sets the unit_qty on the new line item" do
        tool.execute(
          order_receipt_number: order.receipt_number,
          catalog_item_code: catalog_item.code,
          unit_qty: 3
        )
        added_item = order.reload.line_items.last
        expect(added_item.unit_qty).to eq(3)
      end

      it "sets the unit_price from the catalog item" do
        tool.execute(
          order_receipt_number: order.receipt_number,
          catalog_item_code: catalog_item.code
        )
        added_item = order.reload.line_items.last
        expect(added_item.unit_price).to eq(catalog_item.price)
      end
    end

    context "when the order is not in checking_out status" do
      let!(:draft_order) do
        create(:commerce_order).tap do |o|
          o.update_column(:receipt_number, "ORD-2026-0002")
        end
      end

      it "returns a failure message" do
        result = tool.execute(
          order_receipt_number: draft_order.receipt_number,
          catalog_item_code: catalog_item.code
        )
        expect(result).to include("Failure")
        expect(result).to include(draft_order.receipt_number)
        expect(result).to include("checking_out")
      end

      it "does not add any line item" do
        expect do
          tool.execute(
            order_receipt_number: draft_order.receipt_number,
            catalog_item_code: catalog_item.code
          )
        end.not_to change { draft_order.reload.line_items.count }
      end
    end

    context "when the order does not exist" do
      it "returns a failure message" do
        result = tool.execute(
          order_receipt_number: "ORD-0000-9999",
          catalog_item_code: catalog_item.code
        )
        expect(result).to include("Failure")
      end
    end

    context "when the catalog item does not exist" do
      it "returns a failure message" do
        result = tool.execute(
          order_receipt_number: order.receipt_number,
          catalog_item_code: "NO-SUCH-CODE"
        )
        expect(result).to include("Failure")
      end

      it "does not add any line item" do
        expect do
          tool.execute(
            order_receipt_number: order.receipt_number,
            catalog_item_code: "NO-SUCH-CODE"
          )
        end.not_to change { order.reload.line_items.count }
      end
    end
  end
end
