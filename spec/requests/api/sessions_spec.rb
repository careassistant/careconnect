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
        "today_occurred",
        "today_cancelled",
        "cancellation_ratio",
        "avg_duration_seconds",
        "trailing_7day_avg_occurred",
        "trailing_7day_occurred_delta_pct",
        "same_weekday_4week_avg_occurred",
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

  describe "PATCH /api/sessions/:id" do
    context "with op=start" do
      let!(:cashier) { create(:commerce_cashier, account: account) }
      let(:provider) { create(:provider_profile) }
      let(:service) { create(:catalog_service) }
      let(:event) { create(:calendar_event, :queued_customer, to_owner: provider) }

      it "promotes the queued session to in_session" do
        expect do
          patch "/api/sessions/#{event.queue_id}",
            params: {op: "start", provider_code: provider.code, service_codes: [service.code]}
        end.to change { event.reload.status }.from("upcoming").to("in_session")

        expect(response).to have_http_status(:ok)
      end

      it "creates the order for the session" do
        expect do
          patch "/api/sessions/#{event.queue_id}",
            params: {op: "start", provider_code: provider.code, service_codes: [service.code]}
        end.to change(Commerce::Order, :count).by(1)
      end

      context "when no cashier is open" do
        let!(:cashier) { nil }

        it "returns 422 no_cashier" do
          patch "/api/sessions/#{event.queue_id}",
            params: {op: "start", provider_code: provider.code, service_codes: [service.code]}

          expect(response).to have_http_status(:unprocessable_entity)
          expect(response.parsed_body["error"]).to eq("no_cashier")
        end
      end

      context "when a service code is unavailable" do
        it "returns 422 service_unavailable" do
          patch "/api/sessions/#{event.queue_id}",
            params: {op: "start", provider_code: provider.code, service_codes: ["SVC-missing"]}

          expect(response).to have_http_status(:unprocessable_entity)
          expect(response.parsed_body["error"]).to eq("service_unavailable")
        end
      end
    end

    context "with op=cancel" do
      let!(:cashier) { create(:commerce_cashier, account: account) }
      let(:event) { create(:calendar_event, :queued_customer) }

      it "cancels the queued session" do
        expect do
          patch "/api/sessions/#{event.queue_id}",
            params: {op: "cancel", customer_code: event.customer.code}
        end.to change { event.reload.status }.from("upcoming").to("cancelled")

        expect(response).to have_http_status(:ok)
      end

      context "when the customer is not queued" do
        let(:other_customer) { create(:customer_record) }

        it "returns 422 not_queued" do
          patch "/api/sessions/#{event.queue_id}",
            params: {op: "cancel", customer_code: other_customer.code}

          expect(response).to have_http_status(:unprocessable_entity)
          expect(response.parsed_body["error"]).to eq("not_queued")
        end
      end
    end

    context "with op=transfer" do
      let(:from_provider) { create(:provider_profile) }
      let(:to_provider) { create(:provider_profile) }
      let(:event) { create(:calendar_event, :queued_customer, to_owner: from_provider) }

      it "reassigns the queued session to the target provider" do
        expect do
          patch "/api/sessions/#{event.queue_id}",
            params: {op: "transfer", provider_code: to_provider.code, customer_code: event.customer.code}
        end.to change { event.reload.owner }.from(from_provider).to(to_provider)

        expect(response).to have_http_status(:ok)
      end

      it "moves the session to the generic line when provider_code is generic" do
        patch "/api/sessions/#{event.queue_id}",
          params: {op: "transfer", provider_code: "generic", customer_code: event.customer.code}

        expect(response).to have_http_status(:ok)
        expect(event.reload.owner).to eq(Organization.current)
      end
    end

    context "with an unknown op" do
      let(:event) { create(:calendar_event, :queued_customer) }

      it "returns 422 unknown_op" do
        patch "/api/sessions/#{event.queue_id}", params: {op: "frobnicate"}

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("unknown_op")
      end
    end

    context "when not authenticated" do
      before { sign_out :account }

      it "returns 401" do
        event = create(:calendar_event, :queued_customer)

        patch "/api/sessions/#{event.queue_id}",
          params: {op: "cancel", customer_code: event.customer.code}

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end
end
