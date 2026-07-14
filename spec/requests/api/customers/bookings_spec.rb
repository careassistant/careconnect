# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Customers::BookingsController", type: :request do
  let(:account) { create(:account) }
  let(:customer) { create(:customer_record) }

  before { sign_in account }

  describe "GET /api/customers/:id/bookings" do
    it "returns upcoming and tentative bookings ascending by start time" do
      # Use build + save with :create_overlapping_event to bypass slot conflict validations
      event1 = build(:calendar_event, :tentative_booking, customer: customer, booked_date: 2.weeks.from_now)
      event1.save!(context: :create_overlapping_event)
      event2 = build(:calendar_event, :queued_customer, customer: customer, booked_date: 1.day.from_now)
      event2.save!(context: :create_overlapping_event)

      get "/api/customers/#{customer.hashid}/bookings"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body.size).to eq(2)
      expect(Time.zone.parse(body.first["starts_at"])).to be < Time.zone.parse(body.last["starts_at"])
    end

    it "excludes past (occured) sessions" do
      event = build(:calendar_event, :occured_session, customer: customer, booked_date: 1.week.ago)
      event.save!(context: :create_overlapping_event)

      get "/api/customers/#{customer.hashid}/bookings"

      expect(response.parsed_body).to be_empty
    end

    context "when the customer does not exist" do
      it "returns 404 customer_not_found" do
        hashid = customer.hashid
        customer.destroy!
        get "/api/customers/#{hashid}/bookings"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("customer_not_found")
      end
    end
  end
end
