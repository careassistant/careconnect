# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Catalog::ServicesController", type: :request do
  let(:account) { create(:account) }
  let(:admin) do
    create(:account).tap { |a| a.affiliations.first.roles.set!(:admin) }
  end

  describe "GET /api/catalog/services" do
    before { sign_in account }

    it "returns all services ordered by name" do
      create(:catalog_service, name: "Haircut")
      create(:catalog_service, name: "Massage")

      get "/api/catalog/services"

      expect(response).to have_http_status(:ok)
      names = response.parsed_body.map { |s| s["name"] }
      expect(names).to eq(["Haircut", "Massage"])
    end

    it "includes id, code, name, price_cents, status, commission_rate, max_commission_rate" do
      create(:catalog_service)

      get "/api/catalog/services"

      expect(response.parsed_body.first).to include(
        "id", "code", "name", "price_cents", "status",
        "commission_rate", "max_commission_rate"
      )
    end

    it "filters by q param" do
      create(:catalog_service, name: "Haircut")
      create(:catalog_service, name: "Massage")

      get "/api/catalog/services", params: {q: "Hair"}

      expect(response.parsed_body.map { |s| s["name"] }).to eq(["Haircut"])
    end
  end

  describe "GET /api/catalog/services/:id" do
    let!(:service) { create(:catalog_service, name: "Haircut") }

    before { sign_in account }

    it "returns service detail" do
      get "/api/catalog/services/#{service.id}"

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["name"]).to eq("Haircut")
    end

    it "returns 404 for unknown id" do
      get "/api/catalog/services/0"

      expect(response).to have_http_status(:not_found)
    end

    it "includes max_commission_amount_cents and timestamps" do
      priced = create(:catalog_service, price: Money.new(100_000), max_commission_rate: 40)

      get "/api/catalog/services/#{priced.id}"

      expect(response.parsed_body["max_commission_amount_cents"]).to eq(40_000)
      expect(response.parsed_body["created_at"]).to be_present
      expect(response.parsed_body["updated_at"]).to be_present
    end
  end

  describe "POST /api/catalog/services" do
    context "when unauthenticated" do
      it "returns 401" do
        post "/api/catalog/services", params: {name: "Haircut", price_cents: 35000}
        expect(response).to have_http_status(:unauthorized)
      end
    end

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        post "/api/catalog/services", params: {name: "Haircut", price_cents: 35000}
        expect(response).to have_http_status(:forbidden)
        expect(response.parsed_body["error"]).to eq("forbidden")
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "creates the service and returns 201" do
        expect do
          post "/api/catalog/services",
            params: {name: "Deep Tissue Massage", price_cents: 80000, commission_rate: 30, max_commission_rate: 40}
        end.to change(Catalog::Service, :count).by(1)

        expect(response).to have_http_status(:created)
        expect(response.parsed_body["name"]).to eq("Deep Tissue Massage")
      end

      it "enqueues SendAvailableProductsServicesJob after create" do
        expect do
          post "/api/catalog/services",
            params: {name: "Hot Stone Therapy", price_cents: 95000}
        end.to have_enqueued_job(Assistant::SendAvailableProductsServicesJob)
      end

      it "returns 422 with field-keyed errors on invalid params" do
        post "/api/catalog/services", params: {name: "Hi", commission_rate: 150}

        expect(response).to have_http_status(:unprocessable_entity)
        errors = response.parsed_body["errors"]
        expect(errors).to be_a(Hash)
        expect(errors["commission_rate"]).to be_present
      end
    end
  end

  describe "PATCH /api/catalog/services/:id" do
    let!(:service) { create(:catalog_service, name: "Old Name") }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        patch "/api/catalog/services/#{service.id}", params: {name: "New Name"}
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "updates the service" do
        patch "/api/catalog/services/#{service.id}", params: {name: "New Name"}

        expect(response).to have_http_status(:ok)
        expect(service.reload.name).to eq("New Name")
      end

      it "enqueues SendAvailableProductsServicesJob after update" do
        expect do
          patch "/api/catalog/services/#{service.id}", params: {name: "Updated Name"}
        end.to have_enqueued_job(Assistant::SendAvailableProductsServicesJob)
      end

      it "returns 422 with field-keyed errors on invalid params" do
        patch "/api/catalog/services/#{service.id}", params: {commission_rate: 999}

        expect(response).to have_http_status(:unprocessable_entity)
        errors = response.parsed_body["errors"]
        expect(errors).to be_a(Hash)
        expect(errors["commission_rate"]).to be_present
      end

      it "returns 404 for unknown id" do
        patch "/api/catalog/services/0", params: {name: "Ghost"}
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe "DELETE /api/catalog/services/:id" do
    let!(:service) { create(:catalog_service) }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        delete "/api/catalog/services/#{service.id}"
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "soft-deletes the service and returns 204" do
        expect do
          delete "/api/catalog/services/#{service.id}"
        end.to change { Catalog::Service.without_deleted.count }.by(-1)

        expect(response).to have_http_status(:no_content)
      end

      it "returns 404 for unknown id" do
        delete "/api/catalog/services/0"
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe "GET /api/catalog/services/:id/report" do
    let!(:service) { create(:catalog_service, name: "Haircut") }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        get "/api/catalog/services/#{service.id}/report"
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "returns an empty report with default 30-day window" do
        get "/api/catalog/services/#{service.id}/report"

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to include(
          "days" => 30,
          "orders_count" => 0,
          "revenue_cents" => 0,
          "last_ordered_at" => nil,
          "attendant_frequency" => []
        )
      end

      it "honors a whitelisted days param" do
        get "/api/catalog/services/#{service.id}/report", params: {days: 7}
        expect(response.parsed_body["days"]).to eq(7)
      end

      it "falls back to 30 for non-whitelisted days" do
        get "/api/catalog/services/#{service.id}/report", params: {days: 999}
        expect(response.parsed_body["days"]).to eq(30)
      end

      it "includes attendant frequency from completed orders" do
        provider = create(:provider_profile, name: "Maria Cruz")
        order    = create(:commerce_order, attendant: provider)
        create(
          :commerce_order_item,
          order:,
          kind: :service,
          description: "Haircut",
          catalog_item: service,
          unit_price: Money.new(35_000),
          unit_qty: 1
        )
        order.update_columns(status: "completed", completed_at: Time.current)

        get "/api/catalog/services/#{service.id}/report"

        expect(response.parsed_body["orders_count"]).to eq(1)
        expect(response.parsed_body["revenue_cents"]).to eq(35_000)
        expect(response.parsed_body["attendant_frequency"]).to eq(
          [{"name" => "Maria Cruz", "count" => 1}]
        )
      end

      it "returns 404 for unknown id" do
        get "/api/catalog/services/0/report"
        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
