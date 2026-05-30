# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::SessionsController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "GET /api/sessions/summary" do
    it "returns 200 with all summary keys" do
      get "/api/sessions/summary"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body).to include(
        "today_occurred", "today_cancelled", "cancellation_ratio",
        "avg_duration_seconds", "trailing_7day_avg_occurred",
        "trailing_7day_occurred_delta_pct", "same_weekday_4week_avg_occurred",
        "same_weekday_4week_occurred_delta_pct"
      )
    end

    it "returns nil ratio and nil deltas when there are no sessions" do
      get "/api/sessions/summary"

      body = response.parsed_body
      expect(body["cancellation_ratio"]).to be_nil
      expect(body["trailing_7day_occurred_delta_pct"]).to be_nil
      expect(body["same_weekday_4week_occurred_delta_pct"]).to be_nil
    end
  end
end
