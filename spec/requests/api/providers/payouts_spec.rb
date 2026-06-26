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
        post "/api/providers/#{provider.code}/payouts",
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

      post "/api/providers/#{provider.code}/payouts",
        params: {amount_cents: 400_00, payment: {method: "cash"}}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("amount_exceeds_outstanding")
    end

    it "returns 422 for a non-positive amount" do
      earn!(300_00)

      post "/api/providers/#{provider.code}/payouts",
        params: {amount_cents: 0, payment: {method: "cash"}}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("amount_invalid")
    end

    it "returns 422 for an unsupported payment method" do
      earn!(300_00)

      post "/api/providers/#{provider.code}/payouts",
        params: {amount_cents: 100_00, payment: {method: "card"}}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("payment_method_unsupported")
    end

    it "returns 404 for an unknown provider" do
      post "/api/providers/UNKNOWN/payouts", params: {amount_cents: 100_00, payment: {method: "cash"}}

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /api/providers/:provider_id/payouts/:id" do
    it "returns the payout with its settled commissions" do
      earn!(500_00, created_at: 2.days.ago)
      earn!(500_00)
      invoice = Commerce::CommissionPayoutDispatch.new(provider: provider, amount: Money.new(700_00, "PHP")).call

      get "/api/providers/#{provider.code}/payouts/#{invoice.hashid}"

      expect(response).to have_http_status(:ok)
      body      = response.parsed_body
      expect(body["receipt"]).to eq(invoice.receipt_number)
      expect(body["amount"]).to eq({"cents" => 700_00, "currency_iso" => "PHP"})
      expect(body["settled"].size).to eq(2)
      coverages = body["settled"].map { |s| s["coverage"] }
      expect(coverages).to contain_exactly("full", "partial")
    end

    it "returns 404 for a payout belonging to another provider" do
      other   = create(:provider_profile, :without_default_working_hours, name: "Other Person")
      earn!(300_00)
      invoice = Commerce::CommissionPayoutDispatch.new(provider: provider, amount: Money.new(300_00, "PHP")).call

      get "/api/providers/#{other.code}/payouts/#{invoice.hashid}"

      expect(response).to have_http_status(:not_found)
    end

    it "returns 404 for an unknown hashid" do
      get "/api/providers/#{provider.code}/payouts/nonexistent-hashid"

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("payout_not_found")
    end
  end

  describe "GET /api/providers/:provider_id/payouts" do
    it "returns the summary, unpaid commissions, and payout history" do
      earn!(500_00, created_at: 2.days.ago)
      earn!(300_00)
      Commerce::CommissionPayoutDispatch.new(provider: provider, amount: Money.new(500_00, "PHP")).call

      get "/api/providers/#{provider.code}/payouts"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body

      expect(body["summary"]).to include(
        "total_earned",
        "paid_out",
        "outstanding",
        "commissions_count",
        "payouts_count",
        "unpaid_count",
        "oldest_unpaid_date"
      )
      expect(body["summary"]["paid_out"]).to eq({"cents" => 500_00, "currency_iso" => "PHP"})
      expect(body["summary"]["outstanding"]).to eq({"cents" => 300_00, "currency_iso" => "PHP"})
      expect(body["summary"]["payouts_count"]).to eq(1)

      expect(body["unpaid_commissions"]).to be_an(Array)
      expect(body["unpaid_commissions"].first).to include("code", "date", "remaining")

      expect(body["payouts"].size).to eq(1)
      expect(body["payouts"].first).to include("receipt", "hashid", "date", "amount", "settled_count", "status")
      expect(body["payouts"].first["settled_count"]).to eq(1)
    end

    it "returns empty data for a provider with no commissions" do
      get "/api/providers/#{provider.code}/payouts"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["summary"]["outstanding"]).to eq({"cents" => 0, "currency_iso" => "PHP"})
      expect(body["payouts"]).to eq([])
      expect(body["unpaid_commissions"]).to eq([])
    end

    it "paginates payouts with per_page param" do
      earn!(100_00, created_at: 3.days.ago)
      earn!(100_00, created_at: 2.days.ago)
      earn!(100_00, created_at: 1.day.ago)
      3.times { Commerce::CommissionPayoutDispatch.new(provider: provider, amount: Money.new(100_00, "PHP")).call }

      get "/api/providers/#{provider.code}/payouts", params: {per_page: 2}

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["payouts"].size).to eq(2)
    end

    it "returns 404 for an unknown provider" do
      get "/api/providers/UNKNOWN/payouts"

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("provider_not_found")
    end
  end
end
