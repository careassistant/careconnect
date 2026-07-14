# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Customers::SessionSummaryController", type: :request do
  let(:account) { create(:account) }
  let(:customer) { create(:customer_record) }

  before { sign_in account }

  describe "GET /api/customers/:id/session_summary" do
    it "returns 12 weekly buckets, oldest first, with counts of past sessions" do
      create(:calendar_event, :occured_session, customer: customer, booked_date: 1.week.ago)
      create(:calendar_event, :occured_session, customer: customer, booked_date: 3.weeks.ago)

      get "/api/customers/#{customer.hashid}/session_summary"

      expect(response).to have_http_status(:ok)
      weeks = response.parsed_body["weeks"]
      expect(weeks.size).to eq(12)
      expect(weeks.sum { |w| w["count"] }).to eq(2)
      expect(weeks.first["week_start"] <= weeks.last["week_start"]).to be true
    end

    it "excludes sessions older than 12 weeks" do
      create(:calendar_event, :occured_session, customer: customer, booked_date: 20.weeks.ago)

      get "/api/customers/#{customer.hashid}/session_summary"

      weeks = response.parsed_body["weeks"]
      expect(weeks.sum { |w| w["count"] }).to eq(0)
    end

    it "excludes upcoming (not-yet-occured) bookings" do
      create(:calendar_event, :queued_customer, customer: customer, booked_date: 1.hour.ago)

      get "/api/customers/#{customer.hashid}/session_summary"

      weeks = response.parsed_body["weeks"]
      expect(weeks.sum { |w| w["count"] }).to eq(0)
    end

    context "when the customer does not exist" do
      it "returns 404 customer_not_found" do
        hashid = customer.hashid
        customer.destroy!
        get "/api/customers/#{hashid}/session_summary"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("customer_not_found")
      end
    end
  end
end
