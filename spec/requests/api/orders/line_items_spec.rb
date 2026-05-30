# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Orders::LineItemsController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "DELETE /api/orders/:order_id/line_items/:id" do
    context "with two items on the order" do
      let(:order)     { create(:commerce_order, :checking_out) }
      let!(:item_one) { create(:commerce_order_item, :service, order: order) }
      let!(:item_two) { create(:commerce_order_item, :service, order: order) }

      it "destroys the item and returns 204" do
        expect {
          delete "/api/orders/#{order.hashid}/line_items/#{item_one.hashid}"
        }.to change { order.line_items.reload.count }.by(-1)

        expect(response).to have_http_status(:no_content)
      end
    end

    context "when the order does not exist" do
      it "returns 404 order_not_found" do
        order = create(:commerce_order, :checking_out)
        hashid = order.hashid
        order.destroy!
        delete "/api/orders/#{hashid}/line_items/1"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("order_not_found")
      end
    end

    context "when the line item belongs to a different order" do
      let(:order)       { create(:commerce_order, :checking_out) }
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
      let(:order)      { create(:commerce_order, :checking_out) }
      let!(:only_item) { create(:commerce_order_item, :service, order: order) }

      it "returns 422 last_item and does not destroy the item" do
        expect {
          delete "/api/orders/#{order.hashid}/line_items/#{only_item.hashid}"
        }.not_to change { order.line_items.reload.count }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("last_item")
      end
    end
  end
end
