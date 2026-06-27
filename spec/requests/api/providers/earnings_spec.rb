# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Providers::EarningsController", type: :request do
  let(:account)  { create(:account) }
  let(:provider) { create(:provider_profile, :without_default_working_hours) }

  before { sign_in account }

  describe "GET /api/providers/:provider_id/earnings" do
    it "returns the earnings summary with default (today) period" do
      get "/api/providers/#{provider.code}/earnings"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body).to include("sessions", "orders", "invoices", "commissions", "daily")
      expect(body["sessions"]).to include("count", "avg_duration_seconds")
      expect(body["orders"]).to include("count", "total", "avg")
      expect(body["daily"]).to be_an(Array)
    end

    it "accepts period=week" do
      get "/api/providers/#{provider.code}/earnings", params: {period: "week"}

      expect(response).to have_http_status(:ok)
    end

    it "accepts period=month" do
      get "/api/providers/#{provider.code}/earnings", params: {period: "month"}

      expect(response).to have_http_status(:ok)
    end

    it "returns 404 for unknown provider" do
      get "/api/providers/UNKNOWN/earnings"

      expect(response).to have_http_status(:not_found)
    end
  end
end
