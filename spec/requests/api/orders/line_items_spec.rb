# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Orders::LineItemsController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "DELETE /api/orders/:order_id/line_items/:id" do
    context "with two items on the order" do
      let(:order) { create(:commerce_order, :checking_out) }
      let!(:item_one) { create(:commerce_order_item, :service, order: order) }
      let!(:item_two) { create(:commerce_order_item, :service, order: order) }

      it "destroys the item and returns 204" do
        expect do
          delete "/api/orders/#{order.hashid}/line_items/#{item_one.hashid}"
        end.to change { order.line_items.reload.count }.by(-1)

        expect(response).to have_http_status(:no_content)
      end
    end

    context "when the order does not exist" do
      it "returns 404 order_not_found" do
        order  = create(:commerce_order, :checking_out)
        hashid = order.hashid
        order.destroy!
        delete "/api/orders/#{hashid}/line_items/1"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("order_not_found")
      end
    end

    context "when the line item belongs to a different order" do
      let(:order) { create(:commerce_order, :checking_out) }
      let(:other_order) { create(:commerce_order, :checking_out) }
      let!(:other_item) { create(:commerce_order_item, :service, order: other_order) }

      it "returns 404 line_item_not_found" do
        delete "/api/orders/#{order.hashid}/line_items/#{other_item.hashid}"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("line_item_not_found")
      end
    end

    context "when the order is completed" do
      let!(:order_with_item) do
        o = create(:commerce_order, :with_service_item)
        o.update_columns(status: "completed", completed_at: Time.current)
        o
      end

      it "returns 422 order_not_modifiable" do
        item = order_with_item.line_items.first
        delete "/api/orders/#{order_with_item.hashid}/line_items/#{item.hashid}"
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("order_not_modifiable")
      end
    end

    context "when the item is the only one on the order" do
      let(:order) { create(:commerce_order, :checking_out) }
      let!(:only_item) { create(:commerce_order_item, :service, order: order) }

      it "returns 422 last_item and does not destroy the item" do
        expect do
          delete "/api/orders/#{order.hashid}/line_items/#{only_item.hashid}"
        end.not_to change { order.line_items.reload.count }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("last_item")
      end
    end
  end

  describe "PATCH /api/orders/:order_id/line_items/:id" do
    let(:order) { create(:commerce_order, :checking_out) }

    context "with a valid quantity" do
      let!(:item) { create(:commerce_order_item, :service, order: order, unit_price_cents: 50_000, unit_qty: 1) }

      it "updates unit_qty and recomputes the item amount" do
        patch "/api/orders/#{order.hashid}/line_items/#{item.hashid}",
          params: {unit_qty: 3}

        expect(response).to have_http_status(:ok)
        expect(item.reload.unit_qty).to eq(3)
        expect(item.amount_cents).to eq(150_000)
      end

      it "returns the updated order hash with the recomputed total" do
        patch "/api/orders/#{order.hashid}/line_items/#{item.hashid}",
          params: {unit_qty: 2}

        body = response.parsed_body
        expect(body["id"]).to eq(order.hashid)
        expect(body["total"]["cents"]).to eq(100_000)
      end
    end

    context "with a non-positive quantity" do
      let!(:item) { create(:commerce_order_item, :service, order: order, unit_qty: 1) }

      it "returns 422 invalid_quantity and does not change the item" do
        expect do
          patch "/api/orders/#{order.hashid}/line_items/#{item.hashid}", params: {unit_qty: 0}
        end.not_to change { item.reload.unit_qty }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("invalid_quantity")
      end
    end

    context "when the order is not modifiable" do
      let!(:order_with_item) do
        o = create(:commerce_order, :with_service_item)
        o.update_columns(status: "completed", completed_at: Time.current)
        o
      end

      it "returns 422 order_not_modifiable" do
        item = order_with_item.line_items.first
        patch "/api/orders/#{order_with_item.hashid}/line_items/#{item.hashid}", params: {unit_qty: 2}
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("order_not_modifiable")
      end
    end

    context "when the line item belongs to a different order" do
      let(:other_order) { create(:commerce_order, :checking_out) }
      let!(:other_item) { create(:commerce_order_item, :service, order: other_order) }

      it "returns 404 line_item_not_found" do
        patch "/api/orders/#{order.hashid}/line_items/#{other_item.hashid}", params: {unit_qty: 2}
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("line_item_not_found")
      end
    end
  end
end
