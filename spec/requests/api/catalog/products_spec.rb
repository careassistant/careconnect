# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Catalog::ProductsController", type: :request do
  let(:account) { create(:account) }
  let(:admin) do
    create(:account).tap { |a| a.affiliations.first.roles.set!(:admin) }
  end

  describe "GET /api/catalog/products" do
    before { sign_in account }

    it "returns all products ordered by name" do
      create(:catalog_product, name: "Conditioner")
      create(:catalog_product, name: "Shampoo Pro")

      get "/api/catalog/products"

      expect(response).to have_http_status(:ok)
      names = response.parsed_body.map { |p| p["name"] }
      expect(names).to eq(["Conditioner", "Shampoo Pro"])
    end

    it "includes id, code, sku, name, price_cents, status, commission_rate, max_commission_rate" do
      create(:catalog_product)

      get "/api/catalog/products"

      expect(response.parsed_body.first).to include(
        "id",
        "code",
        "sku",
        "name",
        "price_cents",
        "status",
        "commission_rate",
        "max_commission_rate"
      )
    end

    it "filters by q param" do
      create(:catalog_product, name: "Conditioner")
      create(:catalog_product, name: "Shampoo")

      get "/api/catalog/products", params: {q: "Shampoo"}

      expect(response.parsed_body.map { |p| p["name"] }).to eq(["Shampoo"])
    end
  end

  describe "GET /api/catalog/products/:id" do
    let!(:product) { create(:catalog_product, name: "Shampoo") }

    before { sign_in account }

    it "returns product detail" do
      get "/api/catalog/products/#{product.id}"

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["name"]).to eq("Shampoo")
    end

    it "returns 404 for unknown id" do
      get "/api/catalog/products/0"
      expect(response).to have_http_status(:not_found)
    end

    it "includes max_commission_amount_cents and timestamps" do
      priced = create(:catalog_product, price: Money.new(50_000), max_commission_rate: 20)

      get "/api/catalog/products/#{priced.id}"

      expect(response.parsed_body["max_commission_amount_cents"]).to eq(10_000)
      expect(response.parsed_body["created_at"]).to be_present
      expect(response.parsed_body["updated_at"]).to be_present
    end
  end

  describe "POST /api/catalog/products" do
    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        post "/api/catalog/products", params: {name: "Shampoo", price_cents: 50_000}
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "creates the product and returns 201" do
        expect do
          post "/api/catalog/products",
            params: {name: "Argan Oil Shampoo", sku: "AOShamp-001", price_cents: 55_000, commission_rate: 20, max_commission_rate: 30}
        end.to change(Catalog::Product, :count).by(1)

        expect(response).to have_http_status(:created)
        expect(response.parsed_body["name"]).to eq("Argan Oil Shampoo")
      end

      it "enqueues SendAvailableProductsServicesJob after create" do
        expect do
          post "/api/catalog/products",
            params: {name: "Keratin Treatment", sku: "KRT-001", price_cents: 70_000}
        end.to have_enqueued_job(Assistant::SendAvailableProductsServicesJob)
      end

      it "returns 422 with field-keyed errors on invalid params" do
        post "/api/catalog/products", params: {name: "Hi", commission_rate: 150}

        expect(response).to have_http_status(:unprocessable_entity)
        errors = response.parsed_body["errors"]
        expect(errors).to be_a(Hash)
        expect(errors["commission_rate"]).to be_present
      end
    end
  end

  describe "PATCH /api/catalog/products/:id" do
    let!(:product) { create(:catalog_product, name: "Old Name") }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        patch "/api/catalog/products/#{product.id}", params: {name: "New Name"}
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "updates the product" do
        patch "/api/catalog/products/#{product.id}", params: {name: "New Name"}
        expect(response).to have_http_status(:ok)
        expect(product.reload.name).to eq("New Name")
      end

      it "enqueues SendAvailableProductsServicesJob after update" do
        expect do
          patch "/api/catalog/products/#{product.id}", params: {name: "Updated Name"}
        end.to have_enqueued_job(Assistant::SendAvailableProductsServicesJob)
      end

      it "returns 422 with field-keyed errors on invalid params" do
        patch "/api/catalog/products/#{product.id}", params: {commission_rate: 999}

        expect(response).to have_http_status(:unprocessable_entity)
        errors = response.parsed_body["errors"]
        expect(errors).to be_a(Hash)
        expect(errors["commission_rate"]).to be_present
      end
    end
  end

  describe "DELETE /api/catalog/products/:id" do
    let!(:product) { create(:catalog_product) }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        delete "/api/catalog/products/#{product.id}"
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "soft-deletes the product and returns 204" do
        expect do
          delete "/api/catalog/products/#{product.id}"
        end.to change { Catalog::Product.without_deleted.count }.by(-1)

        expect(response).to have_http_status(:no_content)
      end
    end
  end

  describe "GET /api/catalog/products/:id/report" do
    let!(:product) { create(:catalog_product, name: "Shampoo") }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        get "/api/catalog/products/#{product.id}/report"
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "returns an empty report with default 30-day window" do
        get "/api/catalog/products/#{product.id}/report"

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to include(
          "days" => 30,
          "orders_count" => 0,
          "revenue_cents" => 0,
          "last_ordered_at" => nil,
          "attendant_frequency" => []
        )
      end

      it "includes attendant frequency from completed orders" do
        provider = create(:provider_profile, name: "Maria Cruz")
        order    = create(:commerce_order, attendant: provider)
        create(
          :commerce_order_item,
          order:,
          kind: :product,
          description: "Shampoo",
          catalog_item: product,
          unit_price: Money.new(5_000),
          unit_qty: 1
        )
        order.update_columns(status: "completed", completed_at: Time.current)

        get "/api/catalog/products/#{product.id}/report"

        expect(response.parsed_body["orders_count"]).to eq(1)
        expect(response.parsed_body["attendant_frequency"]).to eq(
          [{"name" => "Maria Cruz", "count" => 1}]
        )
      end

      it "returns 404 for unknown id" do
        get "/api/catalog/products/0/report"
        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
