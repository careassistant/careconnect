# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Customers::BookingsController", type: :request do
  let(:account) { create(:account) }
  let(:customer) { create(:customer_record) }

  before { sign_in account }

  describe "GET /api/customers/:id/bookings" do
    it "returns upcoming and tentative bookings ascending by start time" do
      # Create with proper factory methods using real create() calls with validated dates
      # Don't specify customer: so each creates its own
      event1 = create(:calendar_event, :queued_customer, booked_date: 1.hour.from_now)
      event2 = create(:calendar_event, :tentative_booking, booked_date: 3.days.from_now)
      # Reassign to correct customer for assertion
      event1.update!(customer: customer)
      event2.update!(customer: customer)

      get "/api/customers/#{customer.hashid}/bookings"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body.size).to eq(2)
      # Verify ascending order by starts_at
      expect(Time.zone.parse(body.first["starts_at"])).to be < Time.zone.parse(body.last["starts_at"])
      # Verify statuses match the traits' to_create behavior
      expect(event1.reload.status).to eq("upcoming")
      expect(event2.reload.status).to eq("tentative")
    end

    it "excludes past (occured) sessions" do
      create(:calendar_event, :occured_session, customer: customer, booked_date: 1.week.ago)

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
