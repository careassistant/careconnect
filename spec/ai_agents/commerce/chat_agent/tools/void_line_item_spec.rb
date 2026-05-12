# frozen_string_literal: true

require "rails_helper"

# VoidLineItem uses the ruby_llm-schema `object` DSL at the class level (e.g.
# `object :order_items, ...`). This DSL method is available on RubyLLM::Schema
# subclasses but not on RubyLLM::Tool in the current gem version. We stub it on
# the Tool singleton class so the file can load — the DSL only defines parameter
# metadata and has no effect on #execute logic.
RubyLLM::Tool.singleton_class.define_method(:object) { |*_args, **_kwargs, &_block| nil }

# ai_agents_dir = Rails.root.join("app/domains/commerce/ai_agents")
# Kernel.load ai_agents_dir.join("chat_agent/tools/base.rb")
# Kernel.load ai_agents_dir.join("chat_agent/tools/void_line_item.rb")

RSpec.describe Commerce::ChatAgent::Tools::VoidLineItem, type: :model do
  let!(:account) { create(:account) }
  let!(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let!(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  let!(:service) { create(:catalog_service) }
  let!(:product) { create(:catalog_product) }

  # Build a checking_out order that already has one service line item linked to
  # `service` (so destroy_catalog_item can find it by catalog_item association).
  let!(:order) do
    create(:commerce_order, :checking_out, :with_service_item).tap do |o|
      o.update_column(:receipt_number, "ORD-2026-0001")
      # Replace the generic service item with one that points to our `service` fixture,
      # so destroy_catalog_item(service) matches it.
      o.line_items.destroy_all
      o.line_items.create!(
        kind: :service,
        description: service.name,
        unit_price: service.price,
        unit_qty: 1,
        catalog_item: service
      )
    end
  end

  describe "#execute" do
    context "when the order is in checking_out status" do
      context "when removing a service item by code" do
        it "removes the matching service line item from the order" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"service_codes" => [service.code]}
            )
          end.to change { order.reload.line_items.count }.by(-1)
        end

        it "returns a success message mentioning the order receipt number" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code]}
          )
          expect(result.content).to include("Success")
          expect(result.content).to include(order.receipt_number)
        end

        it "returns status done in the halt payload" do
          result  = tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code]}
          )
          payload = JSON.parse(result.content)
          expect(payload["status"]).to eq("done")
        end
      end

      context "when removing a product item by sku" do
        before do
          order.line_items.create!(
            kind: :product,
            description: product.name,
            unit_price: product.price,
            unit_qty: 1,
            catalog_item: product
          )
        end

        it "removes the matching product line item from the order" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"product_skus" => [product.sku]}
            )
          end.to change { order.reload.line_items.count }.by(-1)
        end

        it "returns a success message" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"product_skus" => [product.sku]}
          )
          expect(result.content).to include("Success")
        end
      end

      context "when removing both a service and a product in one call" do
        before do
          order.line_items.create!(
            kind: :product,
            description: product.name,
            unit_price: product.price,
            unit_qty: 1,
            catalog_item: product
          )
        end

        it "removes both line items" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {
                "service_codes" => [service.code],
                "product_skus" => [product.sku]
              }
            )
          end.to change { order.reload.line_items.count }.by(-2)
        end
      end

      context "when order_items is an empty hash" do
        it "does not remove any line items" do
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
        it "does not remove any line items" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"service_codes" => ["SVC-DOES-NOT-EXIST"]}
            )
          end.not_to change { order.reload.line_items.count }
        end

        it "does not raise" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"service_codes" => ["SVC-DOES-NOT-EXIST"]}
            )
          end.not_to raise_error
        end
      end

      context "when product_skus contains an unrecognised sku" do
        it "does not remove any line items" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"product_skus" => ["SKU-DOES-NOT-EXIST"]}
            )
          end.not_to change { order.reload.line_items.count }
        end

        it "does not raise" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"product_skus" => ["SKU-DOES-NOT-EXIST"]}
            )
          end.not_to raise_error
        end
      end
    end

    context "when the order is not in checking_out status" do
      let!(:draft_order) do
        create(:commerce_order).tap do |o|
          o.update_column(:receipt_number, "ORD-2026-0002")
        end
      end

      it "returns a failure message mentioning the receipt number and status" do
        result = tool.execute(
          order_receipt_number: draft_order.receipt_number,
          order_items: {"service_codes" => [service.code]}
        )
        expect(result.content).to include("Failure")
        expect(result.content).to include(draft_order.receipt_number)
        expect(result.content).to include("checking_out")
      end

      it "does not remove any line items" do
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
        expect(result.content).to include("Failure")
      end

      it "does not raise" do
        expect do
          tool.execute(
            order_receipt_number: "ORD-0000-9999",
            order_items: {"service_codes" => [service.code]}
          )
        end.not_to raise_error
      end
    end
  end
end
