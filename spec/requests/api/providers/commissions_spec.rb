# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Providers::CommissionsController", type: :request do
  let(:admin) do
    create(:account).tap { |a| a.affiliations.first.roles.set!(:admin) }
  end
  let(:member) { create(:account) }
  let(:provider) { create(:provider_profile) }

  def manual_commission
    Commerce::ManualCommissionEntry.new(
      provider: provider,
      amount: Money.new(18_400_00, "PHP"),
      earned_on: Date.current - 30
    ).call
  end

  describe "POST /api/providers/:provider_id/commissions" do
    before { sign_in admin }

    let(:valid_params) do
      {amount_cents: 18_400_00, earned_on: (Date.current - 30).iso8601, note: "May 2026 paper ledger"}
    end

    it "creates a manual commission" do
      expect do
        post "/api/providers/#{provider.code}/commissions", params: valid_params
      end.to change(Commerce::Commission, :count).by(1)

      expect(response).to have_http_status(:created)
      commission = Commerce::Commission.order(:id).last
      expect(commission.manual).to be(true)
      expect(commission.recipient).to eq(provider)
      expect(commission.commission_amount).to eq(Money.new(18_400_00, "PHP"))
      expect(commission.note).to eq("May 2026 paper ledger")
    end

    it "returns the created commission payload" do
      post "/api/providers/#{provider.code}/commissions", params: valid_params

      expect(response.parsed_body).to include(
        "note" => "May 2026 paper ledger",
        "manual" => true,
        "status" => "pending"
      )
    end

    it "rejects a zero amount" do
      post "/api/providers/#{provider.code}/commissions", params: valid_params.merge(amount_cents: 0)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("amount_invalid")
    end

    it "rejects a future earned_on" do
      post "/api/providers/#{provider.code}/commissions",
        params: valid_params.merge(earned_on: (Date.current + 1).iso8601)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("earned_on_invalid")
    end

    it "rejects a blank earned_on" do
      post "/api/providers/#{provider.code}/commissions", params: valid_params.merge(earned_on: "")

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("earned_on_invalid")
    end

    it "404s for an unknown provider" do
      post "/api/providers/NOPE/commissions", params: valid_params

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("provider_not_found")
    end
  end

  describe "POST authorization" do
    it "forbids a non-admin account" do
      sign_in member

      post "/api/providers/#{provider.code}/commissions",
        params: {amount_cents: 100_00, earned_on: Date.current.iso8601}

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "DELETE /api/providers/:provider_id/commissions/:id" do
    before { sign_in admin }

    it "cancels the commission" do
      commission = manual_commission

      delete "/api/providers/#{provider.code}/commissions/#{commission.id}"

      expect(response).to have_http_status(:no_content)
      expect(commission.reload.status).to eq("cancelled")
    end

    it "refuses to cancel an order-derived commission" do
      commission = create(:commerce_commission, recipient: provider)

      delete "/api/providers/#{provider.code}/commissions/#{commission.id}"

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("commission_not_manual")
    end

    it "refuses to cancel a commission that already has a payout" do
      commission = manual_commission
      Commerce::CommissionPayout.create!(
        commission: commission,
        invoice: create(:commerce_invoice, :outbound, recipient: provider),
        amount: Money.new(1_000_00, "PHP")
      )

      delete "/api/providers/#{provider.code}/commissions/#{commission.id}"

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("commission_already_paid")
    end

    it "404s for an unknown commission" do
      delete "/api/providers/#{provider.code}/commissions/0"

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body["error"]).to eq("commission_not_found")
    end

    it "forbids a non-admin account" do
      commission = manual_commission
      sign_in member

      delete "/api/providers/#{provider.code}/commissions/#{commission.id}"

      expect(response).to have_http_status(:forbidden)
    end
  end
end
