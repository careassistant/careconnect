# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Providers::PayoutsController", type: :request do
  let(:account) { create(:account) }
  let(:provider) { create(:provider_profile, :without_default_working_hours, name: "Jane Doe") }

  before { sign_in account }

  def earn!(cents, created_at: Time.current)
    create(
      :commerce_commission,
      recipient: provider,
      direction: :debit,
      status: :pending,
      commission_amount_cents: cents,
      tip_amount_cents: 0,
      created_at: created_at
    )
  end

  describe "POST /api/providers/:provider_id/payouts" do
    it "creates a paid outbound payout and settles commissions" do
      earn!(500_00, created_at: 2.days.ago)
      earn!(500_00)

      expect do
        post "/api/providers/#{provider.id}/payouts",
          params: {amount_cents: 700_00, payment: {method: "cash"}}
      end.to change { Commerce::Invoice.outbound.count }.by(1)

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body["status"]).to eq("paid")
      expect(body["amount"]).to eq({"cents" => 700_00, "currency_iso" => "PHP"})
      expect(body["settled"].size).to eq(2)
    end

    it "returns 422 when the amount exceeds outstanding" do
      earn!(300_00)

      post "/api/providers/#{provider.id}/payouts",
        params: {amount_cents: 400_00, payment: {method: "cash"}}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("amount_exceeds_outstanding")
    end

    it "returns 422 for a non-positive amount" do
      earn!(300_00)

      post "/api/providers/#{provider.id}/payouts",
        params: {amount_cents: 0, payment: {method: "cash"}}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("amount_invalid")
    end

    it "returns 422 for an unsupported payment method" do
      earn!(300_00)

      post "/api/providers/#{provider.id}/payouts",
        params: {amount_cents: 100_00, payment: {method: "card"}}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("payment_method_unsupported")
    end

    it "returns 404 for an unknown provider" do
      post "/api/providers/0/payouts", params: {amount_cents: 100_00, payment: {method: "cash"}}

      expect(response).to have_http_status(:not_found)
    end
  end
end
