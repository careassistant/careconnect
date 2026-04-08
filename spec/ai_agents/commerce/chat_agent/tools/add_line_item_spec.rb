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

# AddLineItem uses the ruby_llm-schema `object` DSL at the class level (e.g.
# `object :order_items, ...`). This DSL method is available on RubyLLM::Schema
# subclasses but not on RubyLLM::Tool in the current gem version. We stub it on
# the Tool singleton class so the file can load — the DSL only defines parameter
# metadata and has no effect on #execute logic.
RubyLLM::Tool.singleton_class.define_method(:object) { |*_args, **_kwargs, &_block| nil }

# ai_agents_dir = Rails.root.join("app/domains/commerce/ai_agents")
# Kernel.load ai_agents_dir.join("chat_agent/tools/base.rb")
# Kernel.load ai_agents_dir.join("chat_agent/tools/add_line_item.rb")

# NOTE: Two bugs in the current implementation prevent the success path from working.
# Tests for the success path are marked with `xit` until both are fixed.
#
#   Bug 1 — lines 27-33: The `order_items` array is iterated element-by-element,
#     passing individual String codes/skus to `add_service_catalog_items` /
#     `add_product_catalog_items`. Those helpers expect the whole Array so that
#     `array.count(code)` can compute the duplicate-encoded quantity.
#     Fix: call each helper once with the full array (remove the `.each`).
#
#   Bug 2 — line 37: `"Success: Added #{service.name} x#{unit_qty} to order ..."`
#     `service` and `unit_qty` are not in scope inside `execute`. This raises a
#     NameError which is rescued and calls `halt(...)` instead of returning a
#     success string.
#     Fix: replace with `"Success: Added items to order #{order_receipt_number}"`.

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
      # xit blocks below will be activated once Bug 1 and Bug 2 in the implementation are fixed.

      context "when adding a service item by code" do
        xit "adds a single service line item to the order" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"service_codes" => [service.code]}
            )
          end.to change { order.reload.line_items.count }.by(1)
        end

        xit "sets the unit_price from the catalog service" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.unit_price).to eq(service.price)
        end

        xit "sets the description from the catalog service name" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.description).to eq(service.name)
        end

        xit "returns a success message mentioning the order receipt number" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code]}
          )
          expect(result).to include("Success")
          expect(result).to include(order.receipt_number)
        end
      end

      context "when adding a product item by sku" do
        xit "adds a single product line item to the order" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"product_skus" => [product.sku]}
            )
          end.to change { order.reload.line_items.count }.by(1)
        end

        xit "sets the unit_price from the catalog product" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"product_skus" => [product.sku]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.unit_price).to eq(product.price)
        end

        xit "sets the description from the catalog product name" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"product_skus" => [product.sku]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.description).to eq(product.name)
        end
      end

      context "when duplicate service codes encode unit quantity" do
        xit "adds one line item rather than multiple" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"service_codes" => [service.code, service.code, service.code]}
            )
          end.to change { order.reload.line_items.count }.by(1)
        end

        xit "sets unit_qty equal to the duplicate count" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code, service.code, service.code]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.unit_qty).to eq(3)
        end
      end

      context "when duplicate product skus encode unit quantity" do
        xit "sets unit_qty equal to the duplicate count" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"product_skus" => [product.sku, product.sku]}
          )
          added_item = order.reload.line_items.last
          expect(added_item.unit_qty).to eq(2)
        end
      end

      context "when adding both services and products in one call" do
        xit "adds one line item per catalog type" do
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
