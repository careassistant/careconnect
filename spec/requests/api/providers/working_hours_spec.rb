# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Providers::WorkingHoursController", type: :request do
  let(:account) { create(:account) }
  let(:staff) { create(:provider_profile, :without_default_working_hours) }

  before { sign_in account }

  describe "GET /api/providers/:staff_id/working_hours" do
    it "returns working hours ordered by wday then opening" do
      create(:calendar_working_hour, owner: staff, wday: 1, opening: 14, closing: 17)
      create(:calendar_working_hour, owner: staff, wday: 1, opening: 9, closing: 12)

      get "/api/providers/#{staff.code}/working_hours"

      expect(response).to have_http_status(:ok)
      openings = response.parsed_body.map { |wh| wh["opening"] }
      expect(openings).to eq([9, 14])
    end

    it "serializes id, wday, opening, closing, slots, timezone" do
      create(:calendar_working_hour, owner: staff, wday: 2, opening: 9, closing: 17, slots: 3)

      get "/api/providers/#{staff.code}/working_hours"

      record = response.parsed_body.first
      expect(record).to include("id", "wday", "opening", "closing", "slots", "timezone")
      expect(record["wday"]).to eq(2)
      expect(record["opening"]).to eq(9)
      expect(record["slots"]).to eq(3)
    end

    it "returns 404 when staff not found" do
      get "/api/providers/UNKNOWN/working_hours"

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /api/providers/:staff_id/working_hours" do
    it "creates a working hour slot" do
      expect do
        post "/api/providers/#{staff.code}/working_hours",
          params: {wday: 1, opening: 9, closing: 17, slots: 2}
      end.to have_enqueued_job(Assistant::BroadcastOnSubscribeJob)

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body["wday"]).to eq(1)
      expect(body["opening"]).to eq(9)
      expect(body["slots"]).to eq(2)
    end

    it "defaults slots to 1 when not provided" do
      post "/api/providers/#{staff.code}/working_hours",
        params: {wday: 1, opening: 9, closing: 17}

      expect(response.parsed_body["slots"]).to eq(1)
    end

    it "defaults timezone to organization timezone when not provided" do
      post "/api/providers/#{staff.code}/working_hours",
        params: {wday: 1, opening: 9, closing: 17}

      expect(response.parsed_body["timezone"]).to eq(Organization.current.timezone)
    end

    it "returns 404 when staff not found" do
      post "/api/providers/UNKNOWN/working_hours",
        params: {wday: 1, opening: 9, closing: 17}

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("provider_not_found")
    end
  end

  describe "PATCH /api/providers/:staff_id/working_hours/:id" do
    let(:wh) { create(:calendar_working_hour, owner: staff, wday: 1, opening: 9, closing: 17) }

    it "updates the working hour" do
      expect do
        patch "/api/providers/#{staff.code}/working_hours/#{wh.id}",
          params: {opening: 10, closing: 18}
      end.to have_enqueued_job(Assistant::BroadcastOnSubscribeJob)

      expect(response).to have_http_status(:ok)
      expect(wh.reload.opening).to eq(10)
    end

    it "returns 404 for unknown working hour" do
      patch "/api/providers/#{staff.code}/working_hours/0", params: {opening: 10}

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "DELETE /api/providers/:staff_id/working_hours/:id" do
    it "destroys the working hour" do
      wh = create(:calendar_working_hour, owner: staff)

      expect do
        delete "/api/providers/#{staff.code}/working_hours/#{wh.id}"
      end.to have_enqueued_job(Assistant::BroadcastOnSubscribeJob)

      expect(response).to have_http_status(:no_content)
      expect(Calendar::WorkingHour.find_by(id: wh.id)).to be_nil
    end

    it "returns 404 for unknown working hour" do
      delete "/api/providers/#{staff.code}/working_hours/0"

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("working_hour_not_found")
    end
  end
end
