# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::MeController", type: :request do
  let(:account) { create(:account) }

  context "when not authenticated" do
    it "returns 401" do
      get "/api/me"
      expect(response).to have_http_status(:unauthorized)
    end
  end

  context "when authenticated with no roles" do
    before { sign_in account }

    it "returns 200 with id, name, and empty roles" do
      get "/api/me"
      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["id"]).to eq(account.id)
      expect(body["name"]).to be_present
      expect(body["roles"]).to eq([])
    end
  end

  context "when authenticated as admin" do
    before do
      account.affiliations.first.roles.set!(:admin)
      sign_in account
    end

    it "includes admin in roles" do
      get "/api/me"
      expect(response.parsed_body["roles"]).to include("admin")
    end
  end

  context "when authenticated as owner" do
    before do
      account.affiliations.first.roles.set!(:owner)
      sign_in account
    end

    it "includes owner in roles" do
      get "/api/me"
      expect(response.parsed_body["roles"]).to include("owner")
    end
  end
end
