# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::ProvidersController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "GET /api/providers" do
    it "returns providers ordered alphabetically by name" do
      create(:provider_profile, :without_default_working_hours, name: "Zelda Zzz")
      create(:provider_profile, :without_default_working_hours, name: "Aaron Aaa")

      get "/api/providers"

      expect(response).to have_http_status(:ok)
      names = response.parsed_body.map { |s| s["name"] }
      expect(names).to include("Aaron Aaa", "Zelda Zzz")
      expect(names.index("Aaron Aaa")).to be < names.index("Zelda Zzz")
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

    it "returns code as the id field" do
      staff = create(:provider_profile, :without_default_working_hours)

      get "/api/providers"

      provider_json = response.parsed_body.detect { |p| p["code"] == staff.code }
      expect(provider_json).to be_present
      expect(provider_json["id"]).to eq(staff.code)
    end
  end

  describe "GET /api/providers/:id" do
    let(:staff) { create(:provider_profile, :without_default_working_hours, name: "Jane Doe") }

    it "returns staff detail" do
      get "/api/providers/#{staff.code}"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["name"]).to eq("Jane Doe")
      expect(body).to include("email", "phone", "address", "locale", "timezone", "commission_modifier")
    end

    it "returns 404 for unknown id" do
      get "/api/providers/UNKNOWN"

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("provider_not_found")
    end
  end

  describe "POST /api/providers" do
    it "creates a staff member and parses name parts" do
      expect do
        post "/api/providers", params: {name: "Dr. John Smith", status: "active", locale: "en", timezone: "Asia/Manila", commission_modifier: 5}
      end.to have_enqueued_job(Assistant::BroadcastOnSubscribeJob)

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

    it "creates phone contact when provided" do
      post "/api/providers", params: {name: "Jane Doe", phone: "+639171234567"}

      staff = Provider::Profile.find(response.parsed_body["id"])
      expect(staff.contacts.number.identity).to eq("+639171234567")
    end

    it "creates address contact when provided" do
      post "/api/providers", params: {name: "Jane Doe", address: "123 Main St, Manila"}

      staff = Provider::Profile.find(response.parsed_body["id"])
      expect(staff.contacts.address).to be_present
      expect(staff.contacts.address.full_address).to match(/123 main st/i)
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
      expect do
        patch "/api/providers/#{staff.code}", params: {name: "New Name"}
      end.to have_enqueued_job(Assistant::BroadcastOnSubscribeJob)

      expect(response).to have_http_status(:ok)
      expect(staff.reload.name).to eq("New Name")
    end

    it "upserts email contact" do
      patch "/api/providers/#{staff.code}", params: {email: "new@example.com"}

      expect(staff.reload.contacts.email.identity).to eq("new@example.com")
    end

    it "clears an existing contact when blank value is passed" do
      staff.contacts.create!(type: "Contact::Email", identity: "old@example.com", primary: true)

      patch "/api/providers/#{staff.code}", params: {email: ""}

      expect(staff.reload.contacts.emails.primary.first).to be_nil
    end

    it "returns 422 with errors on invalid params" do
      patch "/api/providers/#{staff.code}", params: {commission_modifier: -1}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["errors"]).to be_present
    end

    it "returns 404 for unknown id" do
      patch "/api/providers/UNKNOWN", params: {name: "Ghost"}

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("provider_not_found")
    end
  end

  describe "DELETE /api/providers/:id" do
    it "destroys the staff member" do
      staff = create(:provider_profile, :without_default_working_hours)

      expect do
        delete "/api/providers/#{staff.code}"
      end.to have_enqueued_job(Assistant::BroadcastOnSubscribeJob)

      expect(response).to have_http_status(:no_content)
      expect(Provider::Profile.find_by(id: staff.id)).to be_nil
    end

    it "returns 404 for unknown id" do
      delete "/api/providers/UNKNOWN"

      expect(response).to have_http_status(:not_found)
    end
  end
end
