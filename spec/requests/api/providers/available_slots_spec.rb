# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Providers::AvailableSlotsController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "GET /api/providers/:provider_id/available_slots" do
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 12, slots: 1) }

    it "returns every open hourly slot for the date" do
      get "/api/providers/#{alice.code}/available_slots", params: {date: monday.iso8601}

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["provider_code"]).to eq(alice.code)
      expect(body["date"]).to eq(monday.iso8601)
      expect(body["slots"]).to eq([9, 10, 11].map { |h| monday.in_time_zone.change(hour: h).iso8601 })
    end

    it "excludes a slot already at capacity" do
      Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: 10))

      get "/api/providers/#{alice.code}/available_slots", params: {date: monday.iso8601}

      expect(response.parsed_body["slots"]).not_to include(monday.in_time_zone.change(hour: 10).iso8601)
    end

    it "returns an empty slots array when the provider has no working hours that weekday" do
      tuesday = monday + 1.day

      get "/api/providers/#{alice.code}/available_slots", params: {date: tuesday.iso8601}

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["slots"]).to eq([])
    end

    it "returns 404 for an unknown provider code" do
      get "/api/providers/UNKNOWN/available_slots", params: {date: monday.iso8601}

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("provider_not_found")
    end

    it "returns 422 for an unparseable date" do
      get "/api/providers/#{alice.code}/available_slots", params: {date: "not a date"}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("invalid_date")
    end

    it "returns 401 when not signed in" do
      sign_out account

      get "/api/providers/#{alice.code}/available_slots", params: {date: monday.iso8601}

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
