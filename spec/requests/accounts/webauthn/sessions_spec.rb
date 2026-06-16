# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Accounts::Webauthn::SessionsController", type: :request do
  let(:account) { create(:account) }
  let!(:identity) { create(:identity, :webauthn, user: account) }

  before { host! "acme-test-01.example.com" }

  describe "GET /accounts/webauthn/session/new" do
    it "returns a JSON challenge" do
      get "/accounts/webauthn/session/new",
        headers: {"Accept" => "application/json"}

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("challenge")
    end

    it "does not restrict to specific credentials (discoverable)" do
      get "/accounts/webauthn/session/new",
        headers: {"Accept" => "application/json"}

      allow_list = response.parsed_body["allowCredentials"]
      expect(allow_list).to be_nil.or(be_empty)
    end

    it "stores the challenge in the session" do
      get "/accounts/webauthn/session/new",
        headers: {"Accept" => "application/json"}

      expect(session[:webauthn_challenge]).to be_present
    end
  end

  describe "POST /accounts/webauthn/session" do
    let(:fake_credential) do
      double(
        "webauthn_credential",
        id: identity.identifier,
        sign_count: identity.sign_count + 1
      )
    end

    before do
      allow(WebAuthn::Credential).to receive(:from_get).and_return(fake_credential)
      allow(fake_credential).to receive(:verify).and_return(true)
      # Seed challenge
      get "/accounts/webauthn/session/new",
        headers: {"Accept" => "application/json"}
    end

    it "returns 200 with redirect_to path" do
      post "/accounts/webauthn/session",
        params: {credential: {}}.to_json,
        headers: {"Content-Type" => "application/json", "Accept" => "application/json"}

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["redirect_to"]).to eq("/app")
    end

    it "signs the account in (sets Warden session)" do
      post "/accounts/webauthn/session",
        params: {credential: {}}.to_json,
        headers: {"Content-Type" => "application/json", "Accept" => "application/json"}

      expect(controller.current_account).to eq(account)
    end

    it "updates sign_count on the identity" do
      original_sign_count = identity.sign_count

      post "/accounts/webauthn/session",
        params: {credential: {}}.to_json,
        headers: {"Content-Type" => "application/json", "Accept" => "application/json"}

      expect(identity.reload.sign_count).to eq(original_sign_count + 1)
    end

    context "when the credential ID is not found" do
      before do
        allow(fake_credential).to receive(:id).and_return("unknown_credential_xyz")
      end

      it "returns 404 with a user-friendly error" do
        post "/accounts/webauthn/session",
          params: {credential: {}}.to_json,
          headers: {"Content-Type" => "application/json", "Accept" => "application/json"}

        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to include("not recognised")
      end
    end

    context "when sign_count mismatch (replay attack)" do
      before do
        allow(fake_credential).to receive(:verify)
          .and_raise(WebAuthn::SignCountVerificationError)
      end

      it "returns 422" do
        post "/accounts/webauthn/session",
          params: {credential: {}}.to_json,
          headers: {"Content-Type" => "application/json", "Accept" => "application/json"}

        expect(response).to have_http_status(:unprocessable_entity)
      end
    end

    context "when WebAuthn signature verification fails" do
      before do
        allow(fake_credential).to receive(:verify)
          .and_raise(WebAuthn::Error, "Invalid signature")
      end

      it "returns 422 with an error message" do
        post "/accounts/webauthn/session",
          params: {credential: {}}.to_json,
          headers: {"Content-Type" => "application/json", "Accept" => "application/json"}

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to be_present
      end
    end
  end
end
