# frozen_string_literal: true

require "rails_helper"

RSpec.describe "GET /api/me", type: :request do
  let!(:account) { create(:account) }

  context "when not authenticated" do
    it "returns 401" do
      get "/api/me"
      expect(response).to have_http_status(:unauthorized)
    end
  end

  context "when authenticated" do
    before { sign_in account }

    it "returns 200" do
      get "/api/me"
      expect(response).to have_http_status(:ok)
    end

    it "returns the account id and name" do
      get "/api/me"
      body = response.parsed_body
      expect(body["id"]).to eq(account.id)
      expect(body["name"]).to eq(account.full_name)
    end

    it "returns an organizations array" do
      get "/api/me"
      expect(response.parsed_body["organizations"]).to be_an(Array)
    end

    describe "organizations shape" do
      let(:affiliation) { account.affiliations.first }

      it "includes the affiliation hashid as id" do
        get "/api/me"
        ids = response.parsed_body["organizations"].map { |o| o["id"] }
        expect(ids).to include(affiliation.hashid)
      end

      it "includes the organization name" do
        get "/api/me"
        names = response.parsed_body["organizations"].map { |o| o["organization"] }
        expect(names).to include(affiliation.organization.name)
      end

      it "marks the affiliation whose organization matches the active tenant as current" do
        get "/api/me"
        current_org_name = Organization.current.name
        current_entry = response.parsed_body["organizations"].find { |o| o["organization"] == current_org_name }
        expect(current_entry["current"]).to be true
      end

      it "marks affiliations for other organizations as not current" do
        get "/api/me"
        current_org_name = Organization.current.name
        other_entries = response.parsed_body["organizations"].reject { |o| o["organization"] == current_org_name }
        expect(other_entries.map { |o| o["current"] }).to all(be false)
      end
    end

    describe "roles" do
      context "when the affiliation has no roles set" do
        it "returns an empty roles array" do
          get "/api/me"
          entry = response.parsed_body["organizations"].first
          expect(entry["roles"]).to eq([])
        end
      end

      context "when the affiliation has the admin role" do
        before { account.affiliations.first.roles.set!(:admin) }

        it "returns admin in roles" do
          get "/api/me"
          entry = response.parsed_body["organizations"].first
          expect(entry["roles"]).to include("admin")
        end
      end

      context "when the affiliation has the owner role" do
        before { account.affiliations.first.roles.set!(:owner) }

        it "returns owner in roles" do
          get "/api/me"
          entry = response.parsed_body["organizations"].first
          expect(entry["roles"]).to include("owner")
        end
      end
    end

    describe "PATCH /api/me with op=switch" do
      let(:affiliation) { account.affiliations.first }

      context "when not authenticated" do
        before { sign_out :account }

        it "returns 401" do
          patch "/api/me", params: {op: "switch", id: affiliation.hashid}
          expect(response).to have_http_status(:unauthorized)
        end
      end

      context "with a valid affiliation hashid" do
        it "stamps switched_at on the affiliation" do
          expect { patch "/api/me", params: {op: "switch", id: affiliation.hashid} }
            .to change { affiliation.reload.switched_at }.from(nil)
        end

        it "returns 204" do
          patch "/api/me", params: {op: "switch", id: affiliation.hashid}
          expect(response).to have_http_status(:no_content)
        end
      end
    end

    describe "ordering" do
      let!(:second_affiliation) { create(:affiliation, account: account, switched_at: 1.minute.from_now) }

      it "lists the most recently switched affiliation first" do
        get "/api/me"
        first_id = response.parsed_body["organizations"].first["id"]
        expect(first_id).to eq(second_affiliation.hashid)
      end
    end
  end
end
