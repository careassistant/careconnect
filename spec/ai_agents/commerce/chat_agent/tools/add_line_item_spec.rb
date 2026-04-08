# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::ChatAgent::Tools::AddLineItem, type: :model do
  let!(:account) { create(:account) }
  let!(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let!(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  let!(:service) { create(:catalog_service) }
  let!(:product) { create(:catalog_product) }

  let!(:order) do
    create(:commerce_order, :checking_out, :with_service_item).tap do |o|
      o.update_column(:receipt_number, "ORD-2026-0001")
    end
  end

  describe "#execute" do
    context "when the order is in checking_out status" do
      context "when adding a service item by code" do
        it "adds a single service line item to the order" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"service_codes" => [service.code]}
            )
          end.to change { order.reload.line_items.count }.by(1)
        end

        it "sets the unit_price from the catalog service" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.unit_price).to eq(service.price)
        end

        it "sets the description from the catalog service name" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.description).to eq(service.name)
        end

        it "returns a success message mentioning the order receipt number" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code]}
          )
          expect(result).to include("Success")
          expect(result).to include(order.receipt_number)
        end
      end

      context "when adding a product item by sku" do
        it "adds a single product line item to the order" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"product_skus" => [product.sku]}
            )
          end.to change { order.reload.line_items.count }.by(1)
        end

        it "sets the unit_price from the catalog product" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"product_skus" => [product.sku]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.unit_price).to eq(product.price)
        end

        it "sets the description from the catalog product name" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"product_skus" => [product.sku]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.description).to eq(product.name)
        end
      end

      context "when duplicate service codes encode unit quantity" do
        it "adds one line item rather than multiple" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"service_codes" => [service.code, service.code, service.code]}
            )
          end.to change { order.reload.line_items.count }.by(1)
        end

        it "sets unit_qty equal to the duplicate count" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code, service.code, service.code]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.unit_qty).to eq(3)
        end
      end

      context "when duplicate product skus encode unit quantity" do
        it "sets unit_qty equal to the duplicate count" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"product_skus" => [product.sku, product.sku]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.unit_qty).to eq(2)
        end
      end

      context "when adding both services and products in one call" do
        it "adds one line item per catalog type" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {
                "service_codes" => [service.code],
                "product_skus" => [product.sku]
              }
            )
          end.to change { order.reload.line_items.count }.by(2)
        end
      end

      context "when order_items is an empty hash" do
        it "does not add any line items" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {}
            )
          end.not_to change { order.reload.line_items.count }
        end

        it "does not raise" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {}
            )
          end.not_to raise_error
        end
      end

      context "when service_codes contains an unrecognised code" do
        it "does not add a line item for the unknown code" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"service_codes" => ["SVC-DOES-NOT-EXIST"]}
            )
          end.not_to change { order.reload.line_items.count }
        end
      end

      context "when product_skus contains an unrecognised sku" do
        it "does not add a line item for the unknown sku" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"product_skus" => ["SKU-DOES-NOT-EXIST"]}
            )
          end.not_to change { order.reload.line_items.count }
        end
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
          order_items: {"service_codes" => [service.code]}
        )
        expect(result).to include("Failure")
        expect(result).to include(draft_order.receipt_number)
        expect(result).to include("checking_out")
      end

      it "does not add any line item" do
        expect do
          tool.execute(
            order_receipt_number: draft_order.receipt_number,
            order_items: {"service_codes" => [service.code]}
          )
        end.not_to change { draft_order.reload.line_items.count }
      end
    end

    context "when the order does not exist" do
      it "returns a failure message" do
        result = tool.execute(
          order_receipt_number: "ORD-0000-9999",
          order_items: {"service_codes" => [service.code]}
        )
        expect(result).to include("Failure")
      end
    end
  end
end
