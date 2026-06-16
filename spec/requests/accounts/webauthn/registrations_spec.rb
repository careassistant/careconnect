# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Accounts::Webauthn::RegistrationsController", type: :request do
  let(:account) { create(:account) }

  describe "GET /accounts/webauthn/registrations/new" do
    context "when authenticated" do
      before { sign_in account }

      it "returns a JSON challenge with rp and user keys" do
        get "/accounts/webauthn/registrations/new",
          headers: {"Accept" => "application/json"}

        expect(response).to have_http_status(:ok)
        body = response.parsed_body
        expect(body).to include("challenge", "rp", "user", "pubKeyCredParams")
      end

      it "stores the challenge in the session" do
        get "/accounts/webauthn/registrations/new",
          headers: {"Accept" => "application/json"}

        expect(session[:webauthn_challenge]).to be_present
      end
    end

    context "when not authenticated" do
      it "returns 401" do
        get "/accounts/webauthn/registrations/new",
          headers: {"Accept" => "application/json"}

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe "GET /accounts/webauthn/registrations" do
    before { sign_in account }

    it "returns an empty array when no webauthn identities exist" do
      get "/accounts/webauthn/registrations",
        headers: {"Accept" => "application/json"}

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
    end

    it "returns enrolled credentials with id, device_name, and created_at" do
      identity = create(:identity, :webauthn, user: account, device_name: "iPhone 15")

      get "/accounts/webauthn/registrations",
        headers: {"Accept" => "application/json"}

      body = response.parsed_body
      expect(body.length).to eq(1)
      expect(body.first).to include(
        "id" => identity.identifier,
        "device_name" => "iPhone 15"
      )
      expect(body.first["created_at"]).to be_present
    end
  end

  describe "POST /accounts/webauthn/registrations" do
    before { sign_in account }

    let(:fake_credential) do
      double(
        "webauthn_credential",
        id: "fake_credential_id_#{SecureRandom.hex(4)}",
        public_key: "fake_public_key",
        sign_count: 0
      )
    end

    before do
      allow(WebAuthn::Credential).to receive(:from_create).and_return(fake_credential)
      allow(fake_credential).to receive(:verify).and_return(true)
      # Seed challenge in session first
      get "/accounts/webauthn/registrations/new",
        headers: {"Accept" => "application/json"}
    end

    it "creates an Identity record with webauthn medium" do
      expect do
        post "/accounts/webauthn/registrations",
          params: {credential: {}, device_name: "iPhone 15"}.to_json,
          headers: {"Content-Type" => "application/json", "Accept" => "application/json"}
      end.to change { account.identities.webauthn_id.count }.by(1)
    end

    it "returns 201" do
      post "/accounts/webauthn/registrations",
        params: {credential: {}, device_name: "iPhone 15"}.to_json,
        headers: {"Content-Type" => "application/json", "Accept" => "application/json"}

      expect(response).to have_http_status(:created)
    end

    it "stores device_name on the identity" do
      post "/accounts/webauthn/registrations",
        params: {credential: {}, device_name: "iPhone 15"}.to_json,
        headers: {"Content-Type" => "application/json", "Accept" => "application/json"}

      expect(account.identities.webauthn_id.last.device_name).to eq("iPhone 15")
    end

    context "when WebAuthn verification fails" do
      before do
        allow(fake_credential).to receive(:verify).and_raise(WebAuthn::Error, "Verification failed")
      end

      it "returns 422 with an error message" do
        post "/accounts/webauthn/registrations",
          params: {credential: {}, device_name: nil}.to_json,
          headers: {"Content-Type" => "application/json", "Accept" => "application/json"}

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to be_present
      end
    end
  end

  describe "DELETE /accounts/webauthn/registrations/:id" do
    before { sign_in account }

    let!(:identity) { create(:identity, :webauthn, user: account) }

    it "destroys the identity" do
      expect do
        delete "/accounts/webauthn/registrations/#{CGI.escape(identity.identifier)}",
          headers: {"Accept" => "application/json"}
      end.to change { account.identities.webauthn_id.count }.by(-1)
    end

    it "returns 204" do
      delete "/accounts/webauthn/registrations/#{CGI.escape(identity.identifier)}",
        headers: {"Accept" => "application/json"}

      expect(response).to have_http_status(:no_content)
    end

    it "returns 404 when identifier belongs to another account" do
      other          = create(:account)
      other_identity = create(:identity, :webauthn, user: other)

      delete "/accounts/webauthn/registrations/#{CGI.escape(other_identity.identifier)}",
        headers: {"Accept" => "application/json"}

      expect(response).to have_http_status(:not_found)
    end
  end
end
