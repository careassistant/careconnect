# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::ProvidersController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "GET /api/providers" do
    it "returns all staff ordered by name" do
      create(:provider_profile, :without_default_working_hours, name: "Alice Doe")
      create(:provider_profile, :without_default_working_hours, name: "Bob Smith")

      get "/api/providers"

      expect(response).to have_http_status(:ok)
      names = response.parsed_body.map { |s| s["name"] }
      expect(names).to eq(["Alice Doe", "Bob Smith"])
    end

    it "filters by q param" do
      create(:provider_profile, :without_default_working_hours, name: "Alice Doe")
      create(:provider_profile, :without_default_working_hours, name: "Bob Smith")

      get "/api/providers", params: {q: "Bob"}

      expect(response).to have_http_status(:ok)
      names = response.parsed_body.map { |s| s["name"] }
      expect(names).to eq(["Bob Smith"])
    end

    it "includes id, code, name, status keys" do
      create(:provider_profile, :without_default_working_hours)

      get "/api/providers"

      expect(response.parsed_body.first).to include("id", "code", "name", "status")
    end
  end

  describe "GET /api/providers/:id" do
    let(:staff) { create(:provider_profile, :without_default_working_hours, name: "Jane Doe") }

    it "returns staff detail" do
      get "/api/providers/#{staff.id}"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["name"]).to eq("Jane Doe")
      expect(body).to include("email", "phone", "address", "locale", "timezone", "commission_modifier")
    end

    it "returns 404 for unknown id" do
      get "/api/providers/0"

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("provider_not_found")
    end
  end

  describe "POST /api/providers" do
    it "creates a staff member and parses name parts" do
      post "/api/providers", params: {name: "Dr. John Smith", status: "active", locale: "en", timezone: "Asia/Manila", commission_modifier: 5}

      expect(response).to have_http_status(:created)
      body    = response.parsed_body
      expect(body["name"]).to be_present
      profile = Provider::Profile.find(body["id"])
      expect(profile.first_name).to eq("John")
      expect(profile.last_name).to eq("Smith")
    end

    it "creates email contact when provided" do
      post "/api/providers", params: {name: "Jane Doe", email: "jane@example.com"}

      staff = Provider::Profile.find(response.parsed_body["id"])
      expect(staff.contacts.email.identity).to eq("jane@example.com")
    end

    it "returns 422 with errors on invalid params" do
      post "/api/providers", params: {name: ""}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["errors"]).to be_present
    end
  end

  describe "PATCH /api/providers/:id" do
    let(:staff) { create(:provider_profile, :without_default_working_hours, name: "Old Name") }

    it "updates the staff member" do
      patch "/api/providers/#{staff.id}", params: {name: "New Name"}

      expect(response).to have_http_status(:ok)
      expect(staff.reload.name).to eq("New Name")
    end

    it "upserts email contact" do
      patch "/api/providers/#{staff.id}", params: {email: "new@example.com"}

      expect(staff.reload.contacts.email.identity).to eq("new@example.com")
    end

    it "returns 404 for unknown id" do
      patch "/api/providers/0", params: {name: "Ghost"}

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("provider_not_found")
    end
  end

  describe "DELETE /api/providers/:id" do
    it "destroys the staff member" do
      staff = create(:provider_profile, :without_default_working_hours)

      delete "/api/providers/#{staff.id}"

      expect(response).to have_http_status(:no_content)
      expect(Provider::Profile.find_by(id: staff.id)).to be_nil
    end

    it "returns 404 for unknown id" do
      delete "/api/providers/0"

      expect(response).to have_http_status(:not_found)
    end
  end
end
