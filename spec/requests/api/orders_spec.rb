# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::OrdersController", type: :request do
  let(:account) { create(:account) }
  let(:customer) { create(:customer_record) }

  before { sign_in account }

  describe "GET /api/orders" do
    it "returns only checking_out orders" do
      checking_out = create(:commerce_order, :checking_out, :with_service_item, customer: customer)
      _pending     = create(:commerce_order, :pending, :with_service_item, customer: customer)
      _completed   = create(:commerce_order, :completed, :with_service_item, customer: customer)

      get "/api/orders"

      expect(response).to have_http_status(:ok)
      ids = response.parsed_body.map { |o| o["id"] }
      expect(ids).to eq([checking_out.hashid])
    end

    it "returns an empty array when no orders are checking_out" do
      create(:commerce_order, :completed, :with_service_item, customer: customer)

      get "/api/orders"

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
    end

    it "includes expected keys in each order" do
      create(:commerce_order, :checking_out, :with_service_item, customer: customer)

      get "/api/orders"

      order = response.parsed_body.first
      expect(order).to include("id", "receipt_number", "status", "total")
    end

    context "when ids param is provided" do
      let(:order_a) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }
      let(:order_b) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }

      it "returns only the orders matching the given ids" do
        get "/api/orders", params: {ids: order_a.hashid}

        expect(response).to have_http_status(:ok)
        ids = response.parsed_body.map { |o| o["id"] }
        expect(ids).to eq([order_a.hashid])
      end

      it "excludes checking_out orders not in ids" do
        _other = order_b  # trigger creation

        get "/api/orders", params: {ids: order_a.hashid}

        ids = response.parsed_body.map { |o| o["id"] }
        expect(ids).to include(order_a.hashid)
        expect(ids).not_to include(order_b.hashid)
      end

      it "excludes an order in ids that is not checking_out" do
        completed = create(:commerce_order, :completed, :with_service_item, customer: customer)

        get "/api/orders", params: {ids: completed.hashid}

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to eq([])
      end

      it "handles multiple ids and returns all matched checking_out orders" do
        get "/api/orders", params: {ids: "#{order_a.hashid},#{order_b.hashid}"}

        ids = response.parsed_body.map { |o| o["id"] }
        expect(ids).to contain_exactly(order_a.hashid, order_b.hashid)
      end

      it "returns an empty array when all ids are invalid hashids" do
        get "/api/orders", params: {ids: "not-a-hashid,also-invalid"}

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to eq([])
      end

      it "returns only the valid matching orders when ids mix valid and invalid hashids" do
        get "/api/orders", params: {ids: "#{order_a.hashid},not-a-hashid"}

        expect(response).to have_http_status(:ok)
        ids = response.parsed_body.map { |o| o["id"] }
        expect(ids).to contain_exactly(order_a.hashid)
      end
    end
  end

  describe "DELETE /api/orders/:id" do
    context "when the order exists and is cancellable" do
      let(:order) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }

      it "cancels the order with the provided reason and returns 204" do
        delete "/api/orders/#{order.hashid}", params: {cancellation_reason: "Customer changed mind"}

        expect(response).to have_http_status(:no_content)
        expect(order.reload.status).to eq("cancelled")
        expect(order.reload.cancellation_reason).to eq("Customer changed mind")
      end

      it "returns 422 when no cancellation_reason is given" do
        delete "/api/orders/#{order.hashid}"

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["errors"]).to be_present
      end
    end

    context "when the order does not exist" do
      it "returns 404 order_not_found" do
        order = create(:commerce_order, :checking_out, :with_service_item, customer: customer)
        hashid = order.hashid
        order.destroy!

        delete "/api/orders/#{hashid}"

        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("order_not_found")
      end
    end

    context "when the order is already in a terminal status" do
      let(:order) { create(:commerce_order, :completed, :with_service_item, customer: customer) }

      it "returns 422 with model errors" do
        delete "/api/orders/#{order.hashid}", params: {cancellation_reason: "Refund"}

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["errors"]).to be_present
      end
    end
  end

  context "when not authenticated" do
    before { sign_out :account }

    it "returns 401 on GET /api/orders" do
      get "/api/orders"

      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body["error"]).to eq("unauthorized")
    end

    it "returns 401 on DELETE /api/orders/:id" do
      order = create(:commerce_order, :checking_out, :with_service_item, customer: customer)

      delete "/api/orders/#{order.hashid}", params: {cancellation_reason: "Gone"}

      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body["error"]).to eq("unauthorized")
    end
  end
end
