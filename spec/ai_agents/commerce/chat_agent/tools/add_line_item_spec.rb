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
          expect(result.content).to include("Success")
          expect(result.content).to include(order.receipt_number)
        end

        it "returns status done in the halt payload" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code]}
          )
          payload = JSON.parse(result.content)
          expect(payload["status"]).to eq("done")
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

    context "when adding adjustment line_items directly" do
      context "with a fixed-amount tax" do
        let(:line_items_payload) do
          [{"kind" => "tax", "amount" => {"unit_price" => 500}, "description" => "Sales tax"}]
        end

        it "adds a tax line item to the order" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"line_items" => line_items_payload}
            )
          end.to change { order.reload.line_items.count }.by(1)
        end

        it "persists the correct kind and amount" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"line_items" => line_items_payload}
          )
          added = order.reload.line_items.tax.last
          expect(added).to be_fixed
          expect(added.unit_price_cents).to eq(500)
          expect(added.description).to eq("Sales tax")
        end
      end

      context "with a percentage discount" do
        let(:line_items_payload) do
          [{"kind" => "discount", "amount" => {"percent" => 10}}]
        end

        it "adds a percentage discount line item" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"line_items" => line_items_payload}
            )
          end.to change { order.reload.line_items.count }.by(1)
        end

        it "persists as percentage amount_type with correct unit_price" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"line_items" => line_items_payload}
          )
          added = order.reload.line_items.discount.last
          expect(added).to be_percentage
          expect(added.unit_price_cents).to eq(10)
        end

        it "generates a default description with percentage display" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"line_items" => line_items_payload}
          )
          added = order.reload.line_items.discount.last
          expect(added.description).to include("discount")
        end
      end

      context "with multiple adjustment items in one call" do
        let(:line_items_payload) do
          [
            {"kind" => "tax", "amount" => {"percent" => 12}},
            {"kind" => "tip", "amount" => {"unit_price" => 200}, "description" => "Gratuity"}
          ]
        end

        it "adds all items to the order" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"line_items" => line_items_payload}
            )
          end.to change { order.reload.line_items.count }.by(2)
        end
      end

      context "with a custom description" do
        it "uses the provided description instead of the default" do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"line_items" => [{"kind" => "fee", "amount" => {"unit_price" => 300}, "description" => "Convenience fee"}]}
          )
          added = order.reload.line_items.fee.last
          expect(added.description).to eq("Convenience fee")
        end
      end

      context "when unit_price is not a number" do
        let(:line_items_payload) do
          [{"kind" => "tax", "amount" => {"unit_price" => "not_a_number"}, "description" => "Sales tax"}]
        end

        it "returns an error message" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"line_items" => line_items_payload}
          )
          expect(result.content).to include("Error")
        end

        it "does not persist any line items" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              order_items: {"line_items" => line_items_payload}
            )
          end.not_to change { order.reload.line_items.count }
        end
      end
    end

    context "when mixing catalog items and adjustment line_items" do
      it "adds all items in a single call" do
        expect do
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {
              "service_codes" => [service.code],
              "line_items" => [{"kind" => "tax", "amount" => {"percent" => 12}}]
            }
          )
        end.to change { order.reload.line_items.count }.by(2)
      end
    end

    context "order total recalculation" do
      it "increases total by the service price after adding a service item" do
        expect {
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code]}
          )
        }.to change { order.reload.total_cents }.by(service.price.cents)
      end

      it "increases total by the product price after adding a product item" do
        expect {
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"product_skus" => [product.sku]}
          )
        }.to change { order.reload.total_cents }.by(product.price.cents)
      end

      it "multiplies price by unit_qty when duplicate service codes are provided" do
        expect {
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"service_codes" => [service.code, service.code, service.code]}
          )
        }.to change { order.reload.total_cents }.by(service.price.cents * 3)
      end

      it "adds fixed adjustment amount to the total" do
        expect {
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"line_items" => [{"kind" => "tax", "amount" => {"unit_price" => 500}, "description" => "Sales tax"}]}
          )
        }.to change { order.reload.total_cents }.by(500)
      end

      it "applies percentage adjustment against the subtotal" do
        initial_subtotal = order.reload.subtotal_cents
        expect {
          tool.execute(
            order_receipt_number: order.receipt_number,
            order_items: {"line_items" => [{"kind" => "discount", "amount" => {"percent" => 10}}]}
          )
        }.to change { order.reload.total_cents }.by(-(initial_subtotal / 10))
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
        expect(result.content).to include("Failure")
        expect(result.content).to include(draft_order.receipt_number)
        expect(result.content).to include("checking_out")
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
        expect(result.content).to include("Failure")
      end
    end
  end
end
